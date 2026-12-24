package main

import (
	"context"
	"encoding/json"
	"fmt"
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
