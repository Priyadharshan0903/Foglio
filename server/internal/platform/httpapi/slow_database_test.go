package httpapi_test

import (
	"bytes"
	"context"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/logging"
	"github.com/Priyadharshan0903/Foglio/server/internal/testkit"
)

// Another save holds the team's lock for longer than this request may take.
func TestTimedOutSave(t *testing.T) {
	var logs bytes.Buffer
	s := testkit.NewTeamWith(t, nil, logging.New(&logs))
	tx, err := s.Pool.Begin(s.Ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Rollback(s.Ctx)
	if _, err := tx.Exec(s.Ctx, "SELECT id FROM teams FOR UPDATE"); err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithTimeout(s.Ctx, time.Second)
	defer cancel()
	op, note := s.NewOp(), testkit.NewNote(1, `,"title":"private-title","body":"private-body"`)
	req := httptest.NewRequestWithContext(ctx, "POST", s.Path+"/notes", strings.NewReader(note))
	req.Header.Set("Authorization", "Bearer "+strings.Repeat("a", 64))
	req.Header.Set("Idempotency-Key", op)
	rec := httptest.NewRecorder()
	s.Mux.ServeHTTP(rec, req)
	if rec.Code != 503 || !strings.Contains(rec.Body.String(), "taking too long") {
		t.Errorf("got %d: %s", rec.Code, rec.Body)
	}
	if got := logs.String(); !strings.Contains(got, `"cause":"LockTeam: timed out"`) || strings.Contains(got, "private") {
		t.Errorf("logged %s", got)
	}
	if err := tx.Rollback(s.Ctx); err != nil {
		t.Fatal(err)
	}
	s.SendOp(t, "a", "POST", s.Path+"/notes", op, note, 200)
}
