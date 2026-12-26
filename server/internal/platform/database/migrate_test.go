package database_test

import (
	"errors"
	"fmt"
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

// Tasks and notes from before migration 00012 get the day and the person they had. The
// server from before it keeps saving tasks while the new one starts.
func TestTaskDatesForOldRows(t *testing.T) {
	ctx, pool := testkit.Database(t)
	if err := database.MigrateTo(ctx, pool, 11); err != nil {
		t.Fatal(err)
	}
	exec := func(sql string, args ...any) {
		t.Helper()
		if _, err := pool.Exec(ctx, sql, args...); err != nil {
			t.Fatal(err)
		}
	}
	exec(`INSERT INTO users (id, issuer, subject) VALUES ($1, 'test', 'alice'), ($2, 'test', 'bob')`, testkit.ID(1), testkit.ID(2))
	exec(`INSERT INTO organizations (id, name) VALUES ($1, 'Studio')`, testkit.ID(3))
	exec(`INSERT INTO teams (id, org_id, name, ticket_key) VALUES ($1, $2, 'Platform', 'PLAT')`, testkit.ID(4), testkit.ID(3))
	const addTask = `INSERT INTO tasks (team_id, id, ticket_number, title, status_id, rank, type, priority, due_at)
		SELECT id, $1, $2, 'Old', 'todo', 'n', 'task', 0, $3::timestamptz FROM teams`
	dates := []struct{ at, day string }{
		{"2026-03-01T00:00:00+05:30", "2026-03-01"}, {"2026-03-01T00:00:00-08:00", "2026-03-01"},
		{"2026-03-01T00:00:00Z", "2026-03-01"}, {"9999-12-31T23:59:59Z", "9999-12-31"},
	}
	for i, date := range dates {
		exec(addTask, testkit.ID(10+i), i+1, date.at)
	}
	exec(addTask, testkit.ID(20), 20, nil)
	exec(`INSERT INTO notes (team_id, id, title, body, folder) SELECT id, $1, '', '', 'Work' FROM teams`, testkit.ID(30))
	exec(`INSERT INTO changes (team_id, seq, kind, entity_id, actor_id) SELECT id, 1, 'task', $1, $2 FROM teams`, testkit.ID(10), testkit.ID(2))
	exec(`INSERT INTO changes (team_id, seq, kind, entity_id, actor_id) SELECT id, 2, 'task', $1, $2 FROM teams`, testkit.ID(10), testkit.ID(1))
	exec(`INSERT INTO changes (team_id, seq, kind, entity_id, actor_id) SELECT id, 3, 'note', $1, $2 FROM teams`, testkit.ID(30), testkit.ID(1))

	if err := testkit.Migrate(ctx, pool); err != nil {
		t.Fatal(err)
	}
	day := func(task int) string {
		t.Helper()
		var day string
		if err := pool.QueryRow(ctx, "SELECT coalesce(due_on::text, '') FROM tasks WHERE id = $1", testkit.ID(task)).Scan(&day); err != nil {
			t.Fatal(err)
		}
		return day
	}
	for i, date := range dates {
		if got := day(10 + i); got != date.day {
			t.Errorf("%s became %s, want %s", date.at, got, date.day)
		}
	}
	if got := day(20); got != "" {
		t.Errorf("a task without a due date got %s", got)
	}
	var task, note, unknown pgtype.UUID
	if err := pool.QueryRow(ctx, `SELECT (SELECT created_by FROM tasks WHERE id = $1), (SELECT created_by FROM notes), (SELECT created_by FROM tasks WHERE id = $2)`,
		testkit.ID(10), testkit.ID(20)).Scan(&task, &note, &unknown); err != nil || task.String() != testkit.ID(2) || note.String() != testkit.ID(1) || unknown.Valid {
		t.Errorf("creators are %v, %v and %v: %v", task, note, unknown, err)
	}

	exec(addTask, testkit.ID(21), 21, "2026-05-01T00:00:00+05:30")
	if got := day(21); got != "2026-05-01" {
		t.Errorf("a task from the previous server got %q", got)
	}
	exec("UPDATE tasks SET due_at = '2026-06-01T00:00:00Z' WHERE id = $1", testkit.ID(21))
	if got := day(21); got != "2026-06-01" {
		t.Errorf("a date moved by the previous server is %q", got)
	}
	exec("UPDATE tasks SET due_at = NULL WHERE id = $1", testkit.ID(21))
	if got := day(21); got != "" {
		t.Errorf("a date cleared by the previous server is still %q", got)
	}
	if err := database.MigrateTo(ctx, pool, 11); err != nil {
		t.Fatal(err)
	}
}

func TestBlockersBecomeRelations(t *testing.T) {
	ctx, pool := testkit.Database(t)
	if err := database.MigrateTo(ctx, pool, 14); err != nil {
		t.Fatal(err)
	}
	if _, err := pool.Exec(ctx, `WITH o AS (INSERT INTO organizations (name) VALUES ('Studio') RETURNING id)
		INSERT INTO teams (org_id, name, ticket_key) SELECT id, 'Platform', 'PLAT' FROM o`); err != nil {
		t.Fatal(err)
	}
	if _, err := pool.Exec(ctx, `INSERT INTO tasks (team_id, id, ticket_number, title, status_id, rank, type, priority)
		SELECT t.id, ('00000000-0000-4000-8000-00000000000' || n)::uuid, n, 'Old', 'todo', 'n', 'task', 0 FROM teams t, generate_series(1, 3) n`); err != nil {
		t.Fatal(err)
	}
	if _, err := pool.Exec(ctx, `INSERT INTO task_blocks SELECT id, $2::uuid, $1::uuid FROM teams UNION ALL SELECT id, $3::uuid, $1::uuid FROM teams UNION ALL SELECT id, $3::uuid, $2::uuid FROM teams`,
		testkit.ID(1), testkit.ID(2), testkit.ID(3)); err != nil {
		t.Fatal(err)
	}
	const pairs = `SELECT string_agg(right(task_id::text, 1) || right(%s::text, 1), ',' ORDER BY task_id, %s) FROM %s`
	expect := func(column, table string) {
		t.Helper()
		var got string
		if err := pool.QueryRow(ctx, fmt.Sprintf(pairs, column, column, table)).Scan(&got); err != nil || got != "21,31,32" {
			t.Fatalf("%s holds %q: %v", table, got, err)
		}
	}
	if err := testkit.Migrate(ctx, pool); err != nil {
		t.Fatal(err)
	}
	expect("related_id", "task_relations WHERE kind = 'blocked_by'")
	if err := database.MigrateTo(ctx, pool, 14); err != nil {
		t.Fatal(err)
	}
	expect("blocked_by", "task_blocks")
}

func TestLabelsFromNames(t *testing.T) {
	ctx, pool := testkit.Database(t)
	if err := database.MigrateTo(ctx, pool, 15); err != nil {
		t.Fatal(err)
	}
	if _, err := pool.Exec(ctx, `WITH o AS (INSERT INTO organizations (name) VALUES ('Studio') RETURNING id)
		INSERT INTO teams (org_id, name, ticket_key) SELECT id, key, key FROM o, unnest(ARRAY['ONE', 'TWO']) key`); err != nil {
		t.Fatal(err)
	}
	for number, names := range []string{`{bug,ui}`, `{Bug,"ui "}`, `{Bug,BUG,bug}`, `{""," "}`, `{}`} {
		if _, err := pool.Exec(ctx, `INSERT INTO tasks (team_id, id, ticket_number, title, status_id, rank, type, priority, labels)
			SELECT id, gen_random_uuid(), $1, 'Old', 'todo', 'n', 'task', 0, $2::text[] FROM teams`, number+1, names); err != nil {
			t.Fatal(err)
		}
	}
	expect := func(sql, want string) {
		t.Helper()
		var got string
		if err := pool.QueryRow(ctx, sql).Scan(&got); err != nil || got != want {
			t.Fatalf("got %q, want %q: %v", got, want, err)
		}
	}
	if err := testkit.Migrate(ctx, pool); err != nil {
		t.Fatal(err)
	}
	expect("SELECT string_agg(t.ticket_key || ':' || l.name, ',' ORDER BY t.ticket_key, l.name) FROM labels l JOIN teams t ON t.id = l.team_id",
		"ONE:Bug,ONE:ui,TWO:Bug,TWO:ui")
	expect(`SELECT string_agg(k.ticket_number || l.name, ',' ORDER BY k.ticket_number, tl.position)
		FROM task_labels tl JOIN tasks k ON k.id = tl.task_id JOIN labels l ON l.id = tl.label_id JOIN teams t ON t.id = k.team_id
		WHERE t.ticket_key = 'ONE'`, "1Bug,1ui,2Bug,2ui,3Bug")
	if err := database.MigrateTo(ctx, pool, 15); err != nil {
		t.Fatal(err)
	}
	expect(`SELECT string_agg(array_to_string(labels, '+'), ',' ORDER BY ticket_number) FROM tasks k JOIN teams t ON t.id = k.team_id WHERE t.ticket_key = 'TWO'`,
		"Bug+ui,Bug+ui,Bug,,")
}

func TestProjectsFromNames(t *testing.T) {
	ctx, pool := testkit.Database(t)
	if err := database.MigrateTo(ctx, pool, 16); err != nil {
		t.Fatal(err)
	}
	if _, err := pool.Exec(ctx, `WITH o AS (INSERT INTO organizations (name) VALUES ('Studio') RETURNING id)
		INSERT INTO teams (org_id, name, ticket_key) SELECT id, key, key FROM o, unnest(ARRAY['ONE', 'TWO']) key`); err != nil {
		t.Fatal(err)
	}
	for number, name := range []any{"launch", "Launch", "Launch ", " ", nil} {
		if _, err := pool.Exec(ctx, `INSERT INTO tasks (team_id, id, ticket_number, title, status_id, rank, type, priority, project)
			SELECT id, gen_random_uuid(), $1, 'Old', 'todo', 'n', 'task', 0, $2::text FROM teams`, number+1, name); err != nil {
			t.Fatal(err)
		}
	}
	expect := func(sql, want string) {
		t.Helper()
		var got string
		if err := pool.QueryRow(ctx, sql).Scan(&got); err != nil || got != want {
			t.Fatalf("got %q, want %q: %v", got, want, err)
		}
	}
	if err := testkit.Migrate(ctx, pool); err != nil {
		t.Fatal(err)
	}
	expect(`SELECT string_agg(t.ticket_key || ':' || p.name, ',' ORDER BY t.ticket_key) FROM projects p
		JOIN project_teams pt ON pt.project_id = p.id JOIN teams t ON t.id = pt.team_id`, "ONE:Launch,TWO:Launch")
	expect(`SELECT string_agg(k.ticket_number || p.name, ',' ORDER BY k.ticket_number) FROM tasks k JOIN projects p ON p.id = k.project_id
		JOIN teams t ON t.id = k.team_id WHERE t.ticket_key = 'ONE'`, "1Launch,2Launch,3Launch")
	if err := database.MigrateTo(ctx, pool, 16); err != nil {
		t.Fatal(err)
	}
	expect("SELECT string_agg(coalesce(project, '-'), ',' ORDER BY ticket_number) FROM tasks k JOIN teams t ON t.id = k.team_id WHERE t.ticket_key = 'TWO'",
		"Launch,Launch,Launch,-,-")
}

func TestCreatorsAndAssigneesFollowTheirTasks(t *testing.T) {
	ctx, pool := testkit.Database(t)
	if err := database.MigrateTo(ctx, pool, 19); err != nil {
		t.Fatal(err)
	}
	if _, err := pool.Exec(ctx, `WITH o AS (INSERT INTO organizations (name) VALUES ('Studio') RETURNING id),
		t AS (INSERT INTO teams (org_id, name, ticket_key) SELECT id, 'Platform', 'PLAT' FROM o RETURNING org_id, id),
		u AS (INSERT INTO users (issuer, subject) SELECT 'test', s FROM unnest(ARRAY['maker', 'assignee', 'left']) s RETURNING id, subject),
		m AS (INSERT INTO org_members (org_id, user_id, role) SELECT o.id, u.id, 'member' FROM o, u WHERE subject <> 'left' RETURNING org_id, user_id)
		INSERT INTO team_members (org_id, team_id, user_id) SELECT m.org_id, t.id, m.user_id FROM m, t`); err != nil {
		t.Fatal(err)
	}
	for number, people := range [][2]string{{"maker", "assignee"}, {"maker", "maker"}, {"left", "assignee"}} {
		if _, err := pool.Exec(ctx, `INSERT INTO tasks (team_id, id, ticket_number, title, status_id, rank, type, priority, created_by, assignee_id)
			SELECT id, gen_random_uuid(), $1, 'Old', 'todo', 'n', 'task', 0, (SELECT id FROM users WHERE subject = $2), (SELECT id FROM users WHERE subject = $3) FROM teams`,
			number+1, people[0], people[1]); err != nil {
			t.Fatal(err)
		}
	}
	if err := testkit.Migrate(ctx, pool); err != nil {
		t.Fatal(err)
	}
	var got string
	if err := pool.QueryRow(ctx, `SELECT string_agg(t.ticket_number || u.subject, ',' ORDER BY t.ticket_number, u.subject)
		FROM task_subscribers s JOIN tasks t ON t.id = s.task_id JOIN users u ON u.id = s.user_id`).Scan(&got); err != nil || got != "1assignee,1maker,2maker,3assignee" {
		t.Fatalf("got %q: %v", got, err)
	}
}
