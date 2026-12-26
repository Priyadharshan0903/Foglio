package httpapi

import (
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"runtime"
	"runtime/debug"
	"time"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/logging"
)

// Observe gives each request an ID and logs one line for it. The ID is also in the
// response, so a person's report can be matched to the log. The URL is never logged,
// because it can hold a sign-in code. The route shows which kind of request it was.
func Observe(next http.Handler, logger *slog.Logger) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		started := time.Now()
		var random [8]byte
		rand.Read(random[:])
		id := hex.EncodeToString(random[:])
		w.Header().Set("X-Request-Id", id)
		r = r.WithContext(logging.WithRequestID(r.Context(), id))
		response := &observed{ResponseWriter: w}
		defer func() {
			failure := recover()
			stopped, _ := failure.(error)
			onPurpose := errors.Is(stopped, http.ErrAbortHandler)
			// Closing the connection is the only way to say that a started answer is incomplete.
			abort := failure != nil && (onPurpose || response.status != 0)
			if failure != nil && !onPurpose {
				logPanic(r, logger, failure)
				if !abort {
					response.Header().Set("Content-Type", "application/json")
					writeProblem(response, unexpected)
				}
			}
			logRequest(r, logger, response.status, time.Since(started))
			if abort {
				panic(http.ErrAbortHandler)
			}
		}()
		next.ServeHTTP(response, r)
	})
}

// A panic can carry any value, so only the runtime's own message is logged.
func logPanic(r *http.Request, logger *slog.Logger, failure any) {
	cause := fmt.Sprintf("%T", failure)
	if err, ok := failure.(runtime.Error); ok {
		cause = err.Error()
	}
	logger.ErrorContext(r.Context(), "request panicked", "route", route(r), "cause", cause, "stack", string(debug.Stack()))
}

// A passing health check comes every few seconds and says nothing.
func logRequest(r *http.Request, logger *slog.Logger, status int, took time.Duration) {
	if status == 0 {
		status = http.StatusOK
	}
	if r.Pattern == healthRoute && status == http.StatusOK {
		return
	}
	logger.InfoContext(r.Context(), "request", "route", route(r), "status", status, "ms", took.Milliseconds())
}

// route is the pattern, such as GET /v1/teams/{team}/statuses, once the router has set it.
func route(r *http.Request) string {
	if r.Pattern == "" {
		return "unknown"
	}
	return r.Pattern
}

// observed remembers the status that was sent.
type observed struct {
	http.ResponseWriter
	status int
}

func (o *observed) WriteHeader(status int) {
	if o.status == 0 {
		o.status = status
	}
	o.ResponseWriter.WriteHeader(status)
}

func (o *observed) Write(b []byte) (int, error) {
	if o.status == 0 {
		o.status = http.StatusOK
	}
	return o.ResponseWriter.Write(b)
}

// Unwrap lets http.ResponseController reach the original writer.
func (o *observed) Unwrap() http.ResponseWriter { return o.ResponseWriter }
