package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"sync"
	"testing"
	"testing/synctest"
	"time"

	"github.com/jackc/pgx/v5/pgconn"
)

// Hands out each job once and records what the worker reports.
type fakeQueue struct {
	mu         sync.Mutex
	waiting    []job
	reports    []int
	finishErrs []error
	lost       bool
	measureErr error
}

func (q *fakeQueue) claim(_ context.Context, running map[string]int) ([]job, error) {
	q.mu.Lock()
	defer q.mu.Unlock()
	var out, left []job
	for _, j := range q.waiting {
		if running[j.Kind] < 2 {
			running[j.Kind]++
			out = append(out, j)
		} else {
			left = append(left, j)
		}
	}
	q.waiting = left
	return out, nil
}

func (q *fakeQueue) extend(context.Context, job) (bool, error) {
	q.mu.Lock()
	defer q.mu.Unlock()
	return !q.lost, nil
}

func (q *fakeQueue) finish(_ context.Context, _ job, status int, _ any) (string, error) {
	q.mu.Lock()
	defer q.mu.Unlock()
	q.reports = append(q.reports, status)
	if len(q.finishErrs) > 0 {
		err := q.finishErrs[0]
		q.finishErrs = q.finishErrs[1:]
		return "", err
	}
	return "done", nil
}

func (q *fakeQueue) metrics(context.Context) (json.RawMessage, error) {
	return json.RawMessage(`{"oldest_seconds":901,"recently_failed":2}`), q.measureErr
}

func (q *fakeQueue) purge(context.Context) (int, error) { return 0, nil }

func (q *fakeQueue) expect(t *testing.T, want ...int) {
	t.Helper()
	q.mu.Lock()
	defer q.mu.Unlock()
	if len(q.reports) != len(want) {
		t.Fatalf("reported %v, expected %v", q.reports, want)
	}
	for i := range want {
		if q.reports[i] != want[i] {
			t.Fatalf("reported %v, expected %v", q.reports, want)
		}
	}
}

func one(kind string) []job {
	return []job{{ID: "stable", Kind: kind, ItemID: "a", Attempt: 1, LeaseSeconds: 30}}
}

func start(q *fakeQueue, handlers map[string]handler) (stop func()) {
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})
	go func() {
		worker{db: q, handlers: handlers, poll: 20 * time.Millisecond, grace: 8 * time.Second}.run(ctx)
		close(done)
	}()
	return func() { cancel(); <-done }
}

func ok(context.Context, job) (int, any) { return 200, nil }

func TestSlowKindLeavesOthersAlone(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		q := &fakeQueue{waiting: append(append(one("slow"), append(one("slow"), one("slow")...)...), one("quick")...)}
		stop := start(q, map[string]handler{"quick": ok, "slow": func(context.Context, job) (int, any) {
			time.Sleep(time.Minute)
			return 200, nil
		}})
		time.Sleep(time.Second)
		q.expect(t, 200)
		time.Sleep(3 * time.Minute)
		q.expect(t, 200, 200, 200, 200)
		stop()
	})
}

func TestLostLeaseStopsTheJob(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		q := &fakeQueue{waiting: one("slow"), lost: true}
		stop := start(q, map[string]handler{"slow": func(ctx context.Context, _ job) (int, any) {
			<-ctx.Done()
			return 503, nil
		}})
		time.Sleep(9 * time.Second)
		q.expect(t)
		time.Sleep(2 * time.Second)
		q.expect(t, 0)
		stop()
	})
}

func TestPanicIsOneFailedAttempt(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		q := &fakeQueue{waiting: append(one("broken"), one("quick")...)}
		stop := start(q, map[string]handler{"quick": func(context.Context, job) (int, any) {
			time.Sleep(time.Second)
			return 200, nil
		}, "broken": func(context.Context, job) (int, any) { panic("bug") }})
		time.Sleep(2 * time.Second)
		q.expect(t, 500, 200)
		stop()
	})
}

func TestReports(t *testing.T) {
	for name, test := range map[string]struct {
		err  error
		want []int
	}{
		"a lost connection is tried again":    {errors.New("connection reset"), []int{200, 200}},
		"a deadlock is tried again":           {&pgconn.PgError{Code: "40P01"}, []int{200, 200}},
		"a refused result fails the job":      {&pgconn.PgError{Code: "22023"}, []int{200, 422}},
		"a lease someone else holds is final": {&pgconn.PgError{Code: "PT409"}, []int{200}},
	} {
		t.Run(name, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				q := &fakeQueue{waiting: one("quick"), finishErrs: []error{test.err}}
				stop := start(q, map[string]handler{"quick": ok})
				time.Sleep(time.Minute)
				q.expect(t, test.want...)
				stop()
			})
		})
	}
}

func TestShutdown(t *testing.T) {
	for name, test := range map[string]struct {
		work time.Duration
		want int
	}{
		"a short job finishes":      {5 * time.Second, 200},
		"a long one is handed back": {time.Hour, 0},
	} {
		t.Run(name, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				q := &fakeQueue{waiting: one("work")}
				stop := start(q, map[string]handler{"work": func(ctx context.Context, _ job) (int, any) {
					select {
					case <-ctx.Done():
						return 503, nil
					case <-time.After(test.work):
						return 200, nil
					}
				}})
				time.Sleep(time.Second)
				began := time.Now()
				stop()
				q.expect(t, test.want)
				if time.Since(began) > 9*time.Second {
					t.Fatal("shutdown took longer than Cloud Run allows")
				}
			})
		})
	}
}

func TestApprovalNotification(t *testing.T) {
	s := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var body map[string]string
		if json.NewDecoder(r.Body).Decode(&body) != nil || body["approval_id"] != "a" || body["event"] != "approved" {
			t.Error("incorrect body")
		}
		if r.Header.Get("Idempotency-Key") != "stable" || r.Header.Get("X-Correlation-ID") != "stable" ||
			r.Header.Get("Authorization") != "Bearer provider" {
			t.Error("incorrect provider headers")
		}
		w.WriteHeader(202)
	}))
	p := provider{s.URL, "provider", s.Client()}
	if status, _ := p.approved(context.Background(), one("approval_notification")[0]); status != 202 {
		t.Fatalf("unexpected status %d", status)
	}
	s.Close()
	if status, _ := p.approved(context.Background(), one("approval_notification")[0]); status != 0 {
		t.Fatalf("no answer must be reported as 0, not %d", status)
	}
}

// Terraform matches these exact fields, so renaming one would silence an alert.
func TestQueueReport(t *testing.T) {
	var out bytes.Buffer
	before := slog.Default()
	defer slog.SetDefault(before)
	slog.SetDefault(slog.New(slog.NewJSONHandler(&out, nil)))
	q := &fakeQueue{}
	if err := (worker{db: q}).logQueue(context.Background()); err != nil {
		t.Fatal(err)
	}
	var line struct {
		Msg     string
		Metrics map[string]float64
	}
	if err := json.Unmarshal(out.Bytes(), &line); err != nil || line.Msg != "queue" ||
		line.Metrics["oldest_seconds"] != 901 || line.Metrics["recently_failed"] != 2 {
		t.Fatalf("unexpected log line %s", out.String())
	}
	out.Reset()
	q.measureErr = errors.New("down")
	if (worker{db: q}).logQueue(context.Background()) == nil || bytes.Contains(out.Bytes(), []byte(`"msg":"queue"`)) {
		t.Fatal("a failed report must not look like a healthy one")
	}
}
