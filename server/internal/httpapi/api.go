// Package httpapi owns the routes served by the optional team backend.
package httpapi

import (
	"context"
	"log/slog"
	"net/http"
	"time"
)

func New(checkSchema func(context.Context) error, logger *slog.Logger) *http.ServeMux {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, r *http.Request) {
		ctx, cancel := context.WithTimeout(r.Context(), 2*time.Second)
		defer cancel()
		w.Header().Set("Content-Type", "application/json")
		w.Header().Set("Cache-Control", "no-store")
		if err := checkSchema(ctx); err != nil {
			// Driver errors may include connection details.
			logger.Warn("database readiness check failed")
			w.WriteHeader(http.StatusServiceUnavailable)
			w.Write([]byte(`{"status":"unavailable"}`))
			return
		}
		w.Write([]byte(`{"status":"ok"}`))
	})
	return mux
}
