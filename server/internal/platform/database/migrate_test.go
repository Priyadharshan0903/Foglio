package database_test

import (
	"errors"
	"testing"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database/db"
	"github.com/Priyadharshan0903/Foglio/server/internal/testkit"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgtype"
)

func TestTeamFoundation(t *testing.T) {
	ctx, pool := testkit.Database(t)
	exec := func(sql string, args ...any) {
		t.Helper()
		if _, err := pool.Exec(ctx, sql, args...); err != nil {
			t.Fatal(err)
		}
	}
	queries := db.New(pool)
	if err := queries.CheckSchema(ctx); err == nil {
		t.Fatal("empty schema reported ready")
	}
	for range 2 {
		if err := testkit.Migrate(ctx, pool); err != nil {
			t.Fatal(err)
		}
	}
	if err := queries.CheckSchema(ctx); err != nil {
		t.Fatal(err)
	}
	insert := func(sql string, args ...any) pgtype.UUID {
		t.Helper()
		var id pgtype.UUID
		if err := pool.QueryRow(ctx, sql+" RETURNING id", args...).Scan(&id); err != nil {
			t.Fatal(err)
		}
		return id
	}
	rejected := func(code, sql string, args ...any) {
		t.Helper()
		_, err := pool.Exec(ctx, sql, args...)
		var pgErr *pgconn.PgError
		if !errors.As(err, &pgErr) || pgErr.Code != code {
			t.Fatalf("expected PostgreSQL error %s, got %v", code, err)
		}
	}
	const createUser = "INSERT INTO users (issuer, subject) VALUES ('test', $1)"
	const createOrg = "INSERT INTO organizations (name) VALUES ($1)"
	const createTeam = "INSERT INTO teams (org_id, name, ticket_key) VALUES ($1, 'Platform', $2)"
	const joinOrg = "INSERT INTO org_members (org_id, user_id, role) VALUES ($1, $2, $3)"
	const joinTeam = "INSERT INTO team_members (org_id, team_id, user_id) VALUES ($1, $2, $3)"
	alice, bob := insert(createUser, "alice"), insert(createUser, "bob")
	orgA, orgB := insert(createOrg, "Studio"), insert(createOrg, "Workshop")
	rejected("23505", createUser, "alice")
	rejected("23514", joinOrg, orgA, alice, "unknown")
	exec(joinOrg, orgA, alice, "owner")
	exec(joinOrg, orgB, bob, "admin")
	teamA, teamB := insert(createTeam, orgA, "PLAT"), insert(createTeam, orgB, "PLAT")
	rejected("23505", createTeam, orgA, "PLAT")
	rejected("23514", createTeam, orgA, "bad-key")
	rejected("23503", joinTeam, orgB, teamB, alice)
	rejected("23503", joinTeam, orgA, teamB, alice)
	exec(joinTeam, orgA, teamA, alice)
	exec(joinTeam, orgB, teamB, bob)
	exec(joinOrg, orgB, alice, "member")

	teams, err := queries.ListTeamsForUser(ctx, alice)
	if err != nil || len(teams) != 1 || teams[0].ID != teamA || teams[0].Role != "owner" {
		t.Fatalf("team listing must require explicit membership: %v %v", teams, err)
	}
	exec("DELETE FROM org_members WHERE org_id=$1 AND user_id=$2", orgA, alice)
	teams, err = queries.ListTeamsForUser(ctx, alice)
	if err != nil || len(teams) != 0 {
		t.Fatalf("losing organization membership must remove team access: %v %v", teams, err)
	}
	exec(joinOrg, orgA, alice, "member")
	teams, err = queries.ListTeamsForUser(ctx, alice)
	if err != nil || len(teams) != 0 {
		t.Fatal("rejoining the organization must not restore old team grants")
	}
}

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
