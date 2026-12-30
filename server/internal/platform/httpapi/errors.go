package httpapi

import (
	"context"
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/logging"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/signin"
)

// Error is a problem the caller can read. Its message says what happened and what to do
// next, and never holds anything private.
type Error struct {
	Status  int    `json:"-"`
	Message string `json:"message"`
}

func NewError(status int, message string) *Error { return &Error{status, message} }

func (e *Error) Error() string { return e.Message }

// SafeText lets the log show the message.
func (e *Error) SafeText() string { return e.Message }

var (
	BadInput   = NewError(400, "Check the fields and try again.")
	Forbidden  = NewError(403, "You don’t have permission to manage this workspace.")
	Unexpected = NewError(500, "Foglio could not complete this request. Refresh and try again.")
	// tooSlow does not say that nothing was saved, because the time can run out during the save.
	tooSlow = NewError(503, "Foglio’s server is taking too long to answer. Try again soon.")
)

// WriteError answers with the problem. Only an unexpected one is logged, with its cause.
func WriteError(ctx context.Context, w http.ResponseWriter, err error, logger *slog.Logger) {
	var problem *Error
	if errors.Is(err, signin.ErrInvalid) {
		logger.InfoContext(ctx, "sign-in refused", "reason", err)
		problem = NewError(401, "Your session has ended. Sign in again.")
	} else if errors.Is(err, signin.ErrUnavailable) {
		logger.WarnContext(ctx, "sign-in could not be checked", "reason", err)
		problem = NewError(503, "Foglio can’t check your sign-in right now. Try again soon.")
	} else if !errors.As(err, &problem) {
		problem = Unexpected
		if errors.Is(ctx.Err(), context.Canceled) {
			logger.InfoContext(ctx, "the client left before the answer", logging.Cause(err))
		} else {
			logger.ErrorContext(ctx, "request failed", logging.Cause(err))
			if errors.Is(err, context.DeadlineExceeded) {
				problem = tooSlow
			}
		}
	}
	writeProblem(w, problem)
}

func writeProblem(w http.ResponseWriter, problem *Error) {
	w.WriteHeader(problem.Status)
	json.NewEncoder(w).Encode(problem)
}
