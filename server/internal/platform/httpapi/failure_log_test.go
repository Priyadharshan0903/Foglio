package httpapi_test

import (
	"bytes"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/httpapi"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/logging"
	"github.com/Priyadharshan0903/Foglio/server/internal/testkit"
)

// PostgreSQL repeats the whole row in the detail of this error. The log may name the
// constraint, but never what the person wrote.
func TestFailureLog(t *testing.T) {
	var logs bytes.Buffer
	logger := logging.New(&logs)
	s := testkit.NewTeamWith(t, nil, logger)
	if _, err := s.Pool.Exec(s.Ctx, "ALTER TABLE notes ADD CONSTRAINT refuses_everything CHECK (false) NOT VALID"); err != nil {
		t.Fatal(err)
	}
	observed := httpapi.Observe(s.Mux, logger)
	send := func(method, path, body string) *httptest.ResponseRecorder {
		rec, req := httptest.NewRecorder(), httptest.NewRequest(method, path, strings.NewReader(body))
		if body != "" {
			req.Header.Set("Authorization", "Bearer "+strings.Repeat("a", 64))
			req.Header.Set("Idempotency-Key", s.NewOp())
		}
		observed.ServeHTTP(rec, req)
		return rec
	}

	if rec := send("POST", s.Path+"/notes", testkit.NewNote(1, `,"title":"private-title","body":"private-body"`)); rec.Code != 500 {
		t.Fatalf("got %d: %s", rec.Code, rec.Body)
	}
	for _, want := range []string{`"cause":"CreateNote: database error 23514: `, "refuses_everything", `"route":"POST /v1/teams/{team}/notes","status":500`, `"request_id":"`} {
		if !strings.Contains(logs.String(), want) {
			t.Errorf("%s is missing from the log: %s", want, logs.String())
		}
	}
	if strings.Contains(logs.String(), "private") {
		t.Errorf("the log repeats what someone wrote: %s", logs.String())
	}
	if rec := send("GET", s.Path+"/changes", ""); rec.Code != 401 || rec.Header().Get("X-Request-Id") == "" {
		t.Errorf("a refused request needs an ID too: %d %v", rec.Code, rec.Header())
	}
}
