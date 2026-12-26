package database_test

import (
	"bytes"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/Priyadharshan0903/Foglio/server/internal/httpapi"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/logging"
)

// PostgreSQL repeats the whole row in the detail of this error. The log may name the
// constraint, but never what the person wrote.
func TestFailureLog(t *testing.T) {
	s := newSyncTeam(t)
	if _, err := s.pool.Exec(s.ctx, "ALTER TABLE notes ADD CONSTRAINT refuses_everything CHECK (false) NOT VALID"); err != nil {
		t.Fatal(err)
	}
	var logs bytes.Buffer
	logger := logging.New(&logs)
	mux := http.NewServeMux()
	httpapi.RegisterLocalWorkspaces(mux, s.pool, httpapi.NewGitHub(s.pool, nil, logger), logger)
	s.mux = httpapi.Observe(mux, logger)

	s.send(t, "a", "POST", s.path+"/notes", newNote(1, `,"title":"private-title","body":"private-body"`), 500)
	for _, want := range []string{`"cause":"database error 23514: `, "refuses_everything", `"route":"POST /v1/teams/{team}/notes","status":500`, `"request_id":"`} {
		if !strings.Contains(logs.String(), want) {
			t.Errorf("%s is missing from the log: %s", want, logs.String())
		}
	}
	if strings.Contains(logs.String(), "private") {
		t.Errorf("the log repeats what someone wrote: %s", logs.String())
	}

	rec := httptest.NewRecorder()
	s.mux.ServeHTTP(rec, httptest.NewRequest("GET", s.path+"/changes", nil))
	if rec.Code != 401 || rec.Header().Get("X-Request-Id") == "" {
		t.Errorf("a refused request needs an ID too: %d %v", rec.Code, rec.Header())
	}
}
