package database_test

import (
	"context"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/Priyadharshan0903/Foglio/server/internal/database"
	"github.com/Priyadharshan0903/Foglio/server/internal/githubapp"
	"github.com/Priyadharshan0903/Foglio/server/internal/httpapi"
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
	github                 *httpapi.GitHub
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

func newNote(id int, extra string) string { return testkit.NewNote(id, extra) }

func newTask(id int) string { return testkit.NewTask(id, "") }

// The old server can still create teams between the migration and the new release,
// so teams added with plain SQL before and after migration 00005 both need columns.
func TestEveryTeamGetsStatuses(t *testing.T) {
	ctx, pool := testkit.Database(t)
	if err := database.MigrateTo(ctx, pool, 4); err != nil {
		t.Fatal(err)
	}
	addTeam := func(key string) {
		t.Helper()
		if _, err := pool.Exec(ctx, `WITH o AS (INSERT INTO organizations (name) VALUES ('Studio') RETURNING id)
			INSERT INTO teams (org_id, name, ticket_key) SELECT id, 'Platform', $1 FROM o`, key); err != nil {
			t.Fatal(err)
		}
	}
	addTeam("OLD")
	if err := testkit.Migrate(ctx, pool); err != nil {
		t.Fatal(err)
	}
	addTeam("NEW")
	for _, key := range []string{"OLD", "NEW"} {
		var got string
		err := pool.QueryRow(ctx, `SELECT coalesce(string_agg(s.id || ':' || s.category, ',' ORDER BY s.position), '')
			FROM statuses s JOIN teams t ON t.id = s.team_id WHERE t.ticket_key = $1`, key).Scan(&got)
		if err != nil || got != "backlog:backlog,todo:todo,in_progress:inProgress,done:done" {
			t.Fatalf("team %s has columns %q: %v", key, got, err)
		}
	}
	for range 2 {
		if err := database.MigrateTo(ctx, pool, 4); err != nil {
			t.Fatal(err)
		}
		if err := testkit.Migrate(ctx, pool); err != nil {
			t.Fatal(err)
		}
	}
}
