package database_test

import (
	"context"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/Priyadharshan0903/Foglio/server/internal/githubapp"
	"github.com/Priyadharshan0903/Foglio/server/internal/modules/github"
	"github.com/Priyadharshan0903/Foglio/server/internal/testkit"
	"github.com/jackc/pgx/v5/pgxpool"
)

type object = testkit.Object

// syncTeam keeps the old short names until these tests move next to their module.
type syncTeam struct {
	*testkit.Team
	ctx                    context.Context
	pool                   *pgxpool.Pool
	mux                    http.Handler
	github                 *github.Service
	org, path, otherPath   string
	userA, userB, outsider string
}

func newSyncTeamWith(t *testing.T, app *githubapp.Client) *syncTeam {
	t.Helper()
	s := testkit.NewTeamWith(t, app, slog.Default())
	return &syncTeam{Team: s, ctx: s.Ctx, pool: s.Pool, mux: s.Mux, github: s.GitHub, org: s.Org, path: s.Path, otherPath: s.OtherPath,
		userA: s.UserA, userB: s.UserB, outsider: s.Outsider}
}

func testID(n int) string { return testkit.ID(n) }

func (s *syncTeam) newOp() string { return s.NewOp() }

func (s *syncTeam) do(device, method, path, op, body string) *httptest.ResponseRecorder {
	return s.Do(device, method, path, op, body)
}

func (s *syncTeam) sendOp(t *testing.T, device, method, path, op, body string, status int) {
	t.Helper()
	s.SendOp(t, device, method, path, op, body, status)
}

func (s *syncTeam) send(t *testing.T, device, method, path, body string, status int) object {
	t.Helper()
	return s.Send(t, device, method, path, body, status)
}

func expect(t *testing.T, item, want object) {
	t.Helper()
	testkit.Expect(t, item, want)
}

func newTask(id int) string { return testkit.NewTask(id, "") }
