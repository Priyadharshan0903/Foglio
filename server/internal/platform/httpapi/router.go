package httpapi

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"strings"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/logging"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/signin"
	"github.com/jackc/pgx/v5/pgtype"
)

// The largest body a route accepts, in bytes. Content is for routes that take long text.
const (
	SmallBody   = 4096
	ContentBody = 2 << 20
)

// SignIn finds out who sent a bearer token, which is empty when there was none.
type SignIn func(ctx context.Context, token string) (signin.Person, error)

// Router serves the routes that need a signed-in person.
type Router struct {
	Mux    *http.ServeMux
	SignIn SignIn
	// FindUser returns the person's user ID, or Forbidden when Foglio does not know them.
	FindUser func(context.Context, signin.Person) (pgtype.UUID, error)
	Logger   *slog.Logger
}

// Handle adds a route. The answer is sent as JSON, or as 204 when it is nil. The user
// always comes from the token, never from anything else the client sent.
func (rt *Router) Handle(route string, maxBody int64, answer func(r *http.Request, user pgtype.UUID) (any, error)) {
	rt.HandlePerson(route, maxBody, func(r *http.Request, person signin.Person) (any, error) {
		user, err := rt.FindUser(r.Context(), person)
		if err != nil {
			return nil, err
		}
		return answer(r, user)
	})
}

// HandlePerson is for routes that also serve someone who has no user yet. The body is read
// before answer runs, so a slow upload never holds a transaction open.
func (rt *Router) HandlePerson(route string, maxBody int64, answer func(*http.Request, signin.Person) (any, error)) {
	rt.Mux.HandleFunc(route, func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "no-store")
		w.Header().Set("Content-Type", "application/json")
		token, ok := strings.CutPrefix(r.Header.Get("Authorization"), "Bearer ")
		if !ok {
			token = ""
		}
		person, err := rt.SignIn(r.Context(), token)
		if err != nil {
			WriteError(r.Context(), w, err, rt.Logger)
			return
		}
		body, err := io.ReadAll(http.MaxBytesReader(w, r.Body, maxBody))
		if err != nil {
			WriteError(r.Context(), w, BadInput, rt.Logger)
			return
		}
		r.Body = io.NopCloser(bytes.NewReader(body))
		response, err := answer(r, person)
		if err != nil {
			WriteError(r.Context(), w, err, rt.Logger)
			return
		}
		if response == nil {
			w.WriteHeader(http.StatusNoContent)
			return
		}
		encoded, err := json.Marshal(response)
		if err != nil {
			WriteError(r.Context(), w, logging.While("write the answer", err), rt.Logger)
			return
		}
		w.Write(encoded)
	})
}

// Read decodes one JSON value and refuses unknown fields. Fields that were not sent keep
// what dest already holds.
func Read(r *http.Request, dest any) bool {
	d := json.NewDecoder(r.Body)
	d.DisallowUnknownFields()
	return d.Decode(dest) == nil && d.Decode(new(any)) == io.EOF
}
