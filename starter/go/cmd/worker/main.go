// Runs background jobs. PostgreSQL decides which jobs are due, how many run at
// once and whether to retry. This program only does what a database cannot.
package main

import (
	"context"
	"log/slog"
	"net/http"
	"net/url"
	"os"
	"os/signal"
	"syscall"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
)

func validEndpoint(raw string) bool {
	u, err := url.Parse(raw)
	return err == nil && u.User == nil && u.Hostname() != "" && u.RawQuery == "" && u.Fragment == "" &&
		(u.Scheme == "https" || (u.Scheme == "http" && (u.Hostname() == "127.0.0.1" || u.Hostname() == "localhost")))
}

func main() {
	slog.SetDefault(slog.New(slog.NewJSONHandler(os.Stdout, nil)))
	notify := provider{
		url:   os.Getenv("PROVIDER_URL"),
		token: os.Getenv("PROVIDER_TOKEN"),
		client: &http.Client{
			Timeout:       10 * time.Second,
			CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
		},
	}
	// Reads PGHOST, PGDATABASE, PGUSER and PGPASSWORD.
	config, err := pgxpool.ParseConfig("")
	if err != nil || os.Getenv("PGHOST") == "" || !validEndpoint(notify.url) {
		slog.Error("configure PGHOST, PGDATABASE, PGUSER, PGPASSWORD and PROVIDER_URL")
		os.Exit(1)
	}
	config.MaxConns = 5
	config.ConnConfig.RuntimeParams["application_name"] = "worker"
	pool, err := pgxpool.NewWithConfig(context.Background(), config)
	if err != nil {
		slog.Error("database setup failed", "error", err)
		os.Exit(1)
	}
	defer pool.Close()

	w := worker{
		db: database{pool},
		// Each kind also has a row in app.job_kind, which holds its limits.
		handlers: map[string]handler{
			"approval_notification": notify.approved,
		},
		poll:  20 * time.Millisecond,
		grace: 8 * time.Second, // Cloud Run allows ten.
	}
	ctx, cancel := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer cancel()
	go func() {
		for ctx.Err() == nil {
			_ = w.logQueue(ctx)
			w.purge(ctx)
			select {
			case <-ctx.Done():
			case <-time.After(time.Minute):
			}
		}
	}()
	w.run(ctx)
}
