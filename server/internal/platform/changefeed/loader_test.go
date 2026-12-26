package changefeed_test

import (
	"bytes"
	"context"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/changefeed"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/httpapi"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/logging"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/signin"
	"github.com/Priyadharshan0903/Foglio/server/internal/testkit"
	"github.com/jackc/pgx/v5/pgtype"
)

// An item without its content means that it was deleted, so a forgotten loader must not
// look like that.
func TestMissingLoader(t *testing.T) {
	s := testkit.NewTeam(t)
	s.Send(t, "a", "POST", s.Path+"/tasks", testkit.NewTask(1, ""), 200)
	var user pgtype.UUID
	if err := user.Scan(s.UserA); err != nil {
		t.Fatal(err)
	}
	var logs bytes.Buffer
	router := &httpapi.Router{Mux: http.NewServeMux(), Logger: logging.New(&logs),
		SignIn:   func(context.Context, string) (signin.Person, error) { return signin.Person{}, nil },
		FindUser: func(context.Context, signin.Person) (pgtype.UUID, error) { return user, nil }}
	changefeed.Register(router, s.Pool, nil)
	rec := httptest.NewRecorder()
	router.Mux.ServeHTTP(rec, httptest.NewRequest("GET", s.Path+"/changes", nil))
	if rec.Code != 500 || !strings.Contains(logs.String(), "no loader for changes of kind task") {
		t.Fatalf("got %d %s, log: %s", rec.Code, rec.Body, logs.String())
	}
}
