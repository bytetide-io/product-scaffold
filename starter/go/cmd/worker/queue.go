package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"maps"
	"net/http"
	"runtime/debug"
	"sync"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"
)

type job struct {
	ID, Kind, ItemID, Lease string
	Payload                 json.RawMessage
	Attempt, LeaseSeconds   int
}

// A handler does one job and answers with an HTTP status: 200 when done, 422 when
// trying again cannot help, 503 to try again later and 0 when nobody answered.
// The result may be nil. PostgreSQL decides what happens next. A handler must stop
// when ctx ends, and may run twice for one job, so make its effect repeatable.
type handler func(ctx context.Context, j job) (status int, result any)

type commands interface {
	claim(ctx context.Context, running map[string]int) ([]job, error)
	extend(ctx context.Context, j job) (bool, error)
	finish(ctx context.Context, j job, status int, result any) (string, error)
	metrics(ctx context.Context) (json.RawMessage, error)
	purge(ctx context.Context) (int, error)
}

type database struct{ pool *pgxpool.Pool }

func (d database) claim(ctx context.Context, running map[string]int) ([]job, error) {
	rows, err := d.pool.Query(ctx, `SELECT id::text, kind, coalesce(item_id::text, ''), lease::text,
		payload, attempt, lease_seconds FROM worker.claim($1)`, running)
	if err != nil {
		return nil, err
	}
	return pgx.CollectRows(rows, pgx.RowToStructByPos[job])
}

func (d database) extend(ctx context.Context, j job) (ok bool, err error) {
	err = d.pool.QueryRow(ctx, "SELECT worker.extend($1, $2)", j.ID, j.Lease).Scan(&ok)
	return ok, err
}

func (d database) finish(ctx context.Context, j job, status int, result any) (outcome string, err error) {
	var data []byte
	if result != nil {
		if data, err = json.Marshal(result); err != nil {
			return "", err
		}
	}
	err = d.pool.QueryRow(ctx, "SELECT worker.finish($1, $2, $3, $4)", j.ID, j.Lease, status, data).Scan(&outcome)
	return outcome, err
}

func (d database) metrics(ctx context.Context) (metrics json.RawMessage, err error) {
	err = d.pool.QueryRow(ctx, "SELECT worker.metrics()").Scan(&metrics)
	return metrics, err
}

func (d database) purge(ctx context.Context) (removed int, err error) {
	err = d.pool.QueryRow(ctx, "SELECT worker.purge()").Scan(&removed)
	return removed, err
}

type worker struct {
	db       commands
	handlers map[string]handler
	poll     time.Duration // How often to look for new jobs.
	grace    time.Duration // How long running jobs may continue after a shutdown signal.
}

const commandTimeout = 5 * time.Second

// Runs until ctx ends, then lets running jobs finish.
func (w worker) run(ctx context.Context) {
	jobs, stop := context.WithCancel(context.Background())
	defer stop()
	var mu sync.Mutex
	var wg sync.WaitGroup
	running := map[string]int{}
	for kind := range w.handlers {
		running[kind] = 0
	}
	freed := make(chan struct{}, 1)
	for ctx.Err() == nil {
		mu.Lock()
		now := maps.Clone(running)
		mu.Unlock()
		// A claim that already started may finish during a shutdown, or its jobs would wait for their lease.
		claimCtx, done := context.WithTimeout(jobs, commandTimeout)
		claimed, err := w.db.claim(claimCtx, now)
		done()
		pause := w.poll
		if err != nil {
			slog.Error("claim failed", "error", err)
			pause = time.Second
		}
		for _, j := range claimed {
			mu.Lock()
			running[j.Kind]++
			mu.Unlock()
			wg.Go(func() {
				w.do(jobs, j)
				mu.Lock()
				running[j.Kind]--
				mu.Unlock()
				select {
				case freed <- struct{}{}:
				default:
				}
			})
		}
		wake := freed
		if err != nil {
			wake = nil
		}
		select {
		case <-ctx.Done():
		case <-wake:
		case <-time.After(pause):
		}
	}
	finished := make(chan struct{})
	go func() { wg.Wait(); close(finished) }()
	select {
	case <-finished:
	case <-time.After(w.grace):
		stop()
		select {
		case <-finished:
		case <-time.After(time.Second):
		}
	}
}

func (w worker) do(parent context.Context, j job) {
	ctx, cancel := context.WithCancel(parent)
	renewing := make(chan struct{})
	defer func() { cancel(); <-renewing }()
	reported := make(chan struct{})
	defer close(reported)
	go func() {
		defer close(renewing)
		w.renew(j, cancel, reported)
	}()

	log := slog.With("job_id", j.ID, "kind", j.Kind, "attempt", j.Attempt)
	start := time.Now()
	status, result := w.handle(ctx, j)
	if ctx.Err() != nil && status/100 != 2 {
		status = 0
	}
	log = log.With("status", status, "run_ms", time.Since(start).Milliseconds())
	start = time.Now()
	outcome, err := w.report(j, status, result)
	if refused(err) {
		log.Error("the database refused the result", "error", err)
		outcome, err = w.report(j, http.StatusUnprocessableEntity, nil)
	}
	log = log.With("ack_ms", time.Since(start).Milliseconds())
	if err != nil {
		log.Error("job report failed", "error", err)
		return
	}
	log.Info("job", "outcome", outcome)
}

// One broken job must not take the others down with it.
func (w worker) handle(ctx context.Context, j job) (status int, result any) {
	defer func() {
		if problem := recover(); problem != nil {
			slog.Error("handler panicked", "job_id", j.ID, "kind", j.Kind, "panic", fmt.Sprint(problem), "stack", string(debug.Stack()))
			status, result = http.StatusInternalServerError, nil
		}
	}()
	return w.handlers[j.Kind](ctx, j)
}

// Keeps the lease until the job is reported. When the lease is lost or the time is up,
// another worker may take the job, so this one stops.
func (w worker) renew(j job, stop context.CancelFunc, reported <-chan struct{}) {
	lease := time.Duration(j.LeaseSeconds) * time.Second
	ticker := time.NewTicker(lease / 3)
	defer ticker.Stop()
	held := time.Now()
	for {
		select {
		case <-reported:
			return
		case <-ticker.C:
		}
		asked := time.Now()
		ctx, done := context.WithTimeout(context.Background(), min(commandTimeout, lease/3))
		ok, err := w.db.extend(ctx, j)
		done()
		if err == nil && ok {
			held = asked
			continue
		}
		if err == nil || time.Since(held) > lease {
			slog.Warn("job stopped", "job_id", j.ID, "kind", j.Kind, "error", err)
			stop()
			return
		}
	}
}

// A lost connection should not cost a finished job another run.
func (w worker) report(j job, status int, result any) (outcome string, err error) {
	for wait := 250 * time.Millisecond; ; wait *= 2 {
		ctx, done := context.WithTimeout(context.Background(), commandTimeout)
		outcome, err = w.db.finish(ctx, j, status, result)
		done()
		var answer *pgconn.PgError
		if err == nil || refused(err) || errors.As(err, &answer) && answer.Code == "PT409" || wait > 2*time.Second {
			return outcome, err
		}
		time.Sleep(wait)
	}
}

// Did PostgreSQL reject the result itself? Lost leases, timeouts, deadlocks and
// a database that is restarting say nothing about it.
func refused(err error) bool {
	var unencodable *json.MarshalerError
	var unsupported *json.UnsupportedTypeError
	var badValue *json.UnsupportedValueError
	if errors.As(err, &unencodable) || errors.As(err, &unsupported) || errors.As(err, &badValue) {
		return true
	}
	var answer *pgconn.PgError
	if !errors.As(err, &answer) || answer.Code == "PT409" {
		return false
	}
	switch answer.Code[:2] {
	case "08", "25", "40", "53", "55", "57", "58":
		return false
	}
	return true
}

// The alerts in Terraform read this line, and also notice when it stops.
func (w worker) logQueue(ctx context.Context) error {
	ctx, done := context.WithTimeout(ctx, commandTimeout)
	defer done()
	metrics, err := w.db.metrics(ctx)
	if err != nil {
		slog.Error("queue metrics failed", "error", err)
		return err
	}
	slog.Info("queue", "metrics", metrics)
	return nil
}

func (w worker) purge(ctx context.Context) {
	for ctx.Err() == nil {
		one, done := context.WithTimeout(ctx, commandTimeout)
		removed, err := w.db.purge(one)
		done()
		if err != nil {
			slog.Error("purge failed", "error", err)
		}
		if err != nil || removed == 0 {
			return
		}
	}
}
