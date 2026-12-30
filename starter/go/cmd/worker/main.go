// One process can drain multiple jobs. Only PostgreSQL decides retry eligibility.
package main

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"net/url"
	"os"
	"os/signal"
	"strings"
	"syscall"
	"time"
)

type worker struct {
	api, token, provider, providerToken string
	client                              *http.Client
}

type delivery struct {
	ID         string `json:"id"`
	Lease      string `json:"lease"`
	ApprovalID string `json:"approval_id"`
}

func (w worker) post(ctx context.Context, endpoint, token, correlation string, body any, result any) (int, error) {
	data, err := json.Marshal(body)
	if err != nil {
		return 0, err
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, endpoint, bytes.NewReader(data))
	if err != nil {
		return 0, err
	}
	req.Header.Set("Content-Type", "application/json")
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	if correlation != "" {
		req.Header.Set("X-Correlation-ID", correlation)
		if result == nil {
			req.Header.Set("Idempotency-Key", correlation)
		}
	}
	res, err := w.client.Do(req)
	if err != nil {
		return 0, err
	}
	defer res.Body.Close()
	if result != nil {
		if res.StatusCode/100 != 2 {
			return res.StatusCode, fmt.Errorf("RPC status %d", res.StatusCode)
		}
		err = json.NewDecoder(io.LimitReader(res.Body, 8192)).Decode(result)
	}
	return res.StatusCode, err
}

func (w worker) once(ctx context.Context) (bool, error) {
	var job *delivery
	status, err := w.post(ctx, w.api+"/rpc/claim_delivery", w.token, "", struct{}{}, &job)
	if err != nil {
		slog.Error("claim failed", "rpc_status", status)
		return false, err
	}
	if job == nil {
		return false, nil
	}
	if job.ID == "" || job.Lease == "" || job.ApprovalID == "" {
		slog.Error("incomplete claim")
		return false, fmt.Errorf("incomplete claim")
	}
	start := time.Now()
	code, err := w.post(ctx, w.provider, w.providerToken, job.ID, map[string]string{
		"approval_id": job.ApprovalID, "event": "approved",
	}, nil)
	if err != nil {
		code = 0
	}
	providerMS := time.Since(start).Milliseconds()
	log := slog.With("delivery_id", job.ID, "provider_status", code, "provider_ms", providerMS)
	start = time.Now()
	var outcome string
	status, err = w.post(ctx, w.api+"/rpc/finish_delivery", w.token, job.ID, map[string]any{
		"p_id": job.ID, "p_lease": job.Lease, "p_status": code,
	}, &outcome)
	log = log.With("ack_ms", time.Since(start).Milliseconds(), "rpc_status", status)
	if err != nil {
		log.Error("delivery acknowledgment failed")
	} else {
		log.Info("delivery", "outcome", outcome)
	}
	return true, err
}

// The alerts in Terraform read this line, and also notice when it stops.
func (w worker) report(ctx context.Context) error {
	var metrics map[string]any
	status, err := w.post(ctx, w.api+"/rpc/delivery_metrics", w.token, "", struct{}{}, &metrics)
	if err != nil {
		slog.Error("queue metrics failed", "rpc_status", status)
		return err
	}
	slog.Info("queue", "metrics", metrics)
	return nil
}

func validEndpoint(raw string) bool {
	u, err := url.Parse(raw)
	return err == nil && u.User == nil && u.Hostname() != "" && u.RawQuery == "" && u.Fragment == "" &&
		(u.Scheme == "https" || (u.Scheme == "http" && (u.Hostname() == "127.0.0.1" || u.Hostname() == "localhost")))
}

func main() {
	slog.SetDefault(slog.New(slog.NewJSONHandler(os.Stdout, nil)))
	w := worker{
		api:           strings.TrimRight(os.Getenv("API_URL"), "/"),
		token:         os.Getenv("DISPATCHER_JWT"),
		provider:      os.Getenv("PROVIDER_URL"),
		providerToken: os.Getenv("PROVIDER_TOKEN"),
		client: &http.Client{
			Timeout:       10 * time.Second,
			CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
		},
	}
	if !validEndpoint(w.api) || !validEndpoint(w.provider) || w.token == "" {
		slog.Error("configure API_URL, DISPATCHER_JWT and PROVIDER_URL")
		os.Exit(1)
	}
	ctx, cancel := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer cancel()
	var reported time.Time
	for ctx.Err() == nil {
		if time.Since(reported) >= time.Minute {
			reported = time.Now()
			_ = w.report(ctx)
		}
		found, err := w.once(ctx)
		if !found || err != nil {
			select {
			case <-ctx.Done():
			case <-time.After(2 * time.Second):
			}
		}
	}
}
