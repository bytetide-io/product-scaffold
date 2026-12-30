package main

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"sync/atomic"
	"testing"
)

func TestLostAcknowledgment(t *testing.T) {
	var claims, calls, reports atomic.Int32
	s := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/rpc/claim_delivery" && r.Header.Get("X-Correlation-ID") != "stable" {
			t.Error("missing delivery correlation")
		}
		switch r.URL.Path {
		case "/rpc/claim_delivery":
			fmt.Fprintf(w, `{"id":"stable","lease":"%d","approval_id":"a"}`, claims.Add(1))
		case "/send":
			calls.Add(1)
			if r.Header.Get("Idempotency-Key") != "stable" || r.Header.Get("Authorization") != "Bearer provider" {
				t.Error("incorrect provider headers")
			}
			w.WriteHeader(202)
		case "/rpc/finish_delivery":
			var result map[string]any
			n := reports.Add(1)
			if json.NewDecoder(r.Body).Decode(&result) != nil || result["p_lease"] != fmt.Sprint(n) || result["p_status"] != float64(202) {
				t.Error("incorrect lease or result")
			}
			if n == 1 {
				w.WriteHeader(503)
				return
			}
			fmt.Fprint(w, `"sent"`)
		}
	}))
	defer s.Close()
	w := worker{s.URL, "dispatcher", s.URL + "/send", "provider", s.Client()}
	if _, err := w.once(context.Background()); err == nil {
		t.Fatal("expected first acknowledgment to fail")
	}
	if _, err := w.once(context.Background()); err != nil || calls.Load() != 2 || reports.Load() != 2 {
		t.Fatal("expected replay with same provider key and fresh lease")
	}
}

// Terraform matches these exact fields, so renaming one would silence an alert.
func TestQueueReport(t *testing.T) {
	status := 200
	s := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/rpc/delivery_metrics" || r.Header.Get("Authorization") != "Bearer dispatcher" {
			t.Error("unexpected request")
		}
		w.WriteHeader(status)
		fmt.Fprint(w, `{"oldest_seconds":901,"recently_failed":2}`)
	}))
	defer s.Close()
	var out bytes.Buffer
	before := slog.Default()
	defer slog.SetDefault(before)
	slog.SetDefault(slog.New(slog.NewJSONHandler(&out, nil)))
	w := worker{api: s.URL, token: "dispatcher", client: s.Client()}
	if err := w.report(context.Background()); err != nil {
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
	status = 503
	if w.report(context.Background()) == nil || bytes.Contains(out.Bytes(), []byte(`"msg":"queue"`)) {
		t.Fatal("a failed report must not look like a healthy one")
	}
}
