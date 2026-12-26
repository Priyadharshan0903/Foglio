package database_test

import (
	"context"
	"errors"
	"fmt"
	"os"
	"testing"
	"time"

	"github.com/Priyadharshan0903/Foglio/server/internal/database"
	"github.com/Priyadharshan0903/Foglio/server/internal/database/db"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgtype"
	"github.com/jackc/pgx/v5/pgxpool"
)

// Each run gets a private schema. Never fall back to the serving database. A missing
// database is a failure, because a skipped test looks like a passing one.
func testDatabase(t *testing.T) (context.Context, *pgxpool.Pool) {
	t.Helper()
	dsn := os.Getenv("TEST_DATABASE_URL")
	if dsn == "" {
		if testing.Short() {
			t.Skip("needs PostgreSQL")
		}
		t.Fatal("run make server-test, or set TEST_DATABASE_URL to a disposable PostgreSQL database")
	}
	ctx, cancel := context.WithTimeout(t.Context(), 30*time.Second)
	t.Cleanup(cancel)
	cfg, err := pgxpool.ParseConfig(dsn)
	if err != nil {
		t.Fatal("invalid TEST_DATABASE_URL")
	}
	schema := fmt.Sprintf("foglio_test_%d", time.Now().UnixNano())
	cfg.AfterConnect = func(ctx context.Context, conn *pgx.Conn) error {
		_, err := conn.Exec(ctx, "SET search_path TO "+schema)
		return err
	}
	pool, err := pgxpool.NewWithConfig(ctx, cfg)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(pool.Close)
	exec := func(sql string, args ...any) {
		t.Helper()
		if _, err := pool.Exec(ctx, sql, args...); err != nil {
			t.Fatal(err)
		}
	}
	exec("CREATE SCHEMA " + schema)
	t.Cleanup(func() {
		cleanup, stop := context.WithTimeout(context.Background(), 5*time.Second)
		defer stop()
		if _, err := pool.Exec(cleanup, "DROP SCHEMA "+schema+" CASCADE"); err != nil {
			t.Error(err)
		}
	})
	var current string
	if err := pool.QueryRow(ctx, "SELECT current_schema()").Scan(&current); err != nil || current != schema {
		t.Fatalf("cannot isolate the test schema: %v", err)
	}
	return ctx, pool
}

func TestTeamFoundation(t *testing.T) {
	ctx, pool := testDatabase(t)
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
		if err := database.Migrate(ctx, pool); err != nil {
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
