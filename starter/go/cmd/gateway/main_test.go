package main

import (
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestHealth(t *testing.T) {
	response := httptest.NewRecorder()
	handler().ServeHTTP(response, httptest.NewRequest(http.MethodGet, "/healthz", nil))
	if response.Header().Get("X-Request-ID") == "" {
		t.Fatal("missing request id")
	}
	if response.Code != http.StatusOK || response.Body.String() != "ok\n" {
		t.Fatalf("health response: %d %q", response.Code, response.Body.String())
	}
}
