package main

import (
	"bytes"
	"context"
	"encoding/json"
	"log/slog"
	"net/http"
)

type provider struct {
	url, token string
	client     *http.Client
}

// Tells the provider about one approval. The job's ID is the same on every try,
// so the provider can ignore repeats.
func (p provider) approved(ctx context.Context, j job) (int, any) {
	data, err := json.Marshal(map[string]string{"approval_id": j.ItemID, "event": "approved"})
	if err != nil {
		return http.StatusUnprocessableEntity, nil
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, p.url, bytes.NewReader(data))
	if err != nil {
		return http.StatusUnprocessableEntity, nil
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Idempotency-Key", j.ID)
	req.Header.Set("X-Correlation-ID", j.ID)
	if p.token != "" {
		req.Header.Set("Authorization", "Bearer "+p.token)
	}
	res, err := p.client.Do(req)
	if err != nil {
		slog.Warn("provider did not answer", "job_id", j.ID)
		return 0, nil
	}
	defer res.Body.Close()
	return res.StatusCode, nil
}
