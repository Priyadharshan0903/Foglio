package httpapi

import (
	"bytes"
	"context"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/logging"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/signin"
	"github.com/jackc/pgx/v5/pgtype"
)

func TestRouter(t *testing.T) {
	ada := pgtype.UUID{Bytes: [16]byte{1}, Valid: true}
	router := &Router{Mux: http.NewServeMux(), Logger: slog.New(slog.DiscardHandler),
		SignIn: func(_ context.Context, token string) (signin.Person, error) {
			if token == "" {
				return signin.Person{}, signin.ErrInvalid
			}
			return signin.Person{Subject: token}, nil
		},
		FindUser: func(_ context.Context, person signin.Person) (pgtype.UUID, error) {
			if person.Subject != "ada" {
				return pgtype.UUID{}, Forbidden
			}
			return ada, nil
		}}
	called := false
	router.Handle("POST /items", 20, func(r *http.Request, user pgtype.UUID) (any, error) {
		called = true
		input := struct{ Name, Kept string }{Kept: "yes"}
		if user != ada || !Read(r, &input) {
			return nil, BadInput
		}
		if input.Name == "" {
			return nil, nil
		}
		return input, nil
	})
	for _, c := range []struct {
		name, authorization, body string
		status                    int
		called                    bool
		want                      string
	}{
		{"answer", "Bearer ada", `{"name":"a"}`, 200, true, `{"Name":"a","Kept":"yes"}`},
		{"no answer", "Bearer ada", `{}`, 204, true, ""},
		{"unknown field", "Bearer ada", `{"x":1}`, 400, true, BadInput.Message},
		{"two values", "Bearer ada", `{} {}`, 400, true, BadInput.Message},
		{"too large", "Bearer ada", `{"name":"` + strings.Repeat("a", 20) + `"}`, 400, false, BadInput.Message},
		{"unknown person", "Bearer grace", `{}`, 403, false, Forbidden.Message},
		{"other scheme", "Basic ada", `{}`, 401, false, "Sign in again"},
		{"signed out", "", `{}`, 401, false, "Sign in again"},
	} {
		called = false
		rec, req := httptest.NewRecorder(), httptest.NewRequest("POST", "/items", strings.NewReader(c.body))
		req.Header.Set("Authorization", c.authorization)
		router.Mux.ServeHTTP(rec, req)
		if rec.Code != c.status || called != c.called || !strings.Contains(rec.Body.String(), c.want) || rec.Header().Get("Cache-Control") != "no-store" {
			t.Errorf("%s: got %d, called %v: %s", c.name, rec.Code, called, rec.Body)
		}
	}
}

// An empty success looks like a real answer to the Mac app, and nobody would find out why.
func TestAnswerThatCannotBeJSON(t *testing.T) {
	var logs bytes.Buffer
	router := &Router{Mux: http.NewServeMux(), Logger: logging.New(&logs),
		SignIn: func(context.Context, string) (signin.Person, error) { return signin.Person{}, nil }}
	router.HandlePerson("GET /late", SmallBody, func(*http.Request, signin.Person) (any, error) {
		return time.Date(10_000, 1, 1, 0, 0, 0, 0, time.UTC), nil
	})
	rec := httptest.NewRecorder()
	router.Mux.ServeHTTP(rec, httptest.NewRequest("GET", "/late", nil))
	if rec.Code != 500 || !strings.Contains(rec.Body.String(), Unexpected.Message) || !strings.Contains(logs.String(), `"cause":"write the answer: `) {
		t.Fatalf("got %d %s, log: %s", rec.Code, rec.Body, logs.String())
	}
}
