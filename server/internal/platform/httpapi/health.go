// Package httpapi has what every route needs: sign-in, answers, errors and the request log.
package httpapi

import (
	"context"
	"log/slog"
	"net/http"
	"time"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/logging"
)

const healthRoute = "GET /healthz"

// New serves the readiness check. Other routes are added to it.
func New(checkSchema func(context.Context) error, logger *slog.Logger) *http.ServeMux {
	mux := http.NewServeMux()
	mux.HandleFunc(healthRoute, func(w http.ResponseWriter, r *http.Request) {
		ctx, cancel := context.WithTimeout(r.Context(), 2*time.Second)
		defer cancel()
		w.Header().Set("Content-Type", "application/json")
		w.Header().Set("Cache-Control", "no-store")
		if err := checkSchema(ctx); err != nil {
			logger.WarnContext(ctx, "database readiness check failed", logging.Cause(err))
			w.WriteHeader(http.StatusServiceUnavailable)
			w.Write([]byte(`{"status":"unavailable"}`))
			return
		}
		w.Write([]byte(`{"status":"ok"}`))
	})
	return mux
}
