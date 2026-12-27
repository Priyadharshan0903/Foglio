// Package testkit runs the whole API against a private PostgreSQL schema.
package testkit

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"os"
	"reflect"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/Priyadharshan0903/Foglio/server/internal/modules/comments"
	"github.com/Priyadharshan0903/Foglio/server/internal/modules/cycles"
	"github.com/Priyadharshan0903/Foglio/server/internal/modules/github"
	"github.com/Priyadharshan0903/Foglio/server/internal/modules/inbox"
	"github.com/Priyadharshan0903/Foglio/server/internal/modules/notes"
	"github.com/Priyadharshan0903/Foglio/server/internal/modules/orgs"
	"github.com/Priyadharshan0903/Foglio/server/internal/modules/projects"
	"github.com/Priyadharshan0903/Foglio/server/internal/modules/tasks"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/changefeed"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/githubapp"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/httpapi"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

// Database gives each test a private schema. It never falls back to the serving database.
// A missing database is a failure, because a skipped test looks like a passing one.
func Database(t *testing.T) (context.Context, *pgxpool.Pool) {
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
	// Packages run at the same time, so the process is part of the name.
	schema := fmt.Sprintf("foglio_test_%d_%d", os.Getpid(), time.Now().UnixNano())
	cfg.AfterConnect = func(ctx context.Context, conn *pgx.Conn) error {
		_, err := conn.Exec(ctx, "SET search_path TO "+schema)
		return err
	}
	pool, err := pgxpool.NewWithConfig(ctx, cfg)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(pool.Close)
	if _, err := pool.Exec(ctx, "CREATE SCHEMA "+schema); err != nil {
		t.Fatal(err)
	}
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

// Migrate takes turns with other packages. Without that, the migration tool finds its lock
// taken and tries again only after five seconds.
func Migrate(ctx context.Context, pool *pgxpool.Pool) error {
	return pool.AcquireFunc(ctx, func(conn *pgxpool.Conn) error {
		const turn = 20260107
		if _, err := conn.Exec(ctx, "SELECT pg_advisory_lock($1)", turn); err != nil {
			return err
		}
		migrated := database.Migrate(ctx, pool)
		_, err := conn.Exec(ctx, "SELECT pg_advisory_unlock($1)", turn)
		return errors.Join(migrated, err)
	})
}

// Object is a decoded JSON object.
type Object = map[string]any

// Team has two members, whose devices are "a" and "b". Device "c" belongs to another team.
type Team struct {
	Ctx                    context.Context
	Pool                   *pgxpool.Pool
	GitHub                 *github.Service
	Mux                    *http.ServeMux
	Org, Path, OtherPath   string
	UserA, UserB, Outsider string

	operations atomic.Int64
}

func NewTeam(t *testing.T) *Team {
	t.Helper()
	return NewTeamWith(t, nil, slog.Default())
}

// NewTeamWith sets up a team on a server that has a GitHub App and its own logger.
func NewTeamWith(t *testing.T, app *githubapp.Client, logger *slog.Logger) *Team {
	t.Helper()
	ctx, pool := Database(t)
	if err := Migrate(ctx, pool); err != nil {
		t.Fatal(err)
	}
	s := &Team{Ctx: ctx, Pool: pool, Mux: http.NewServeMux()}
	s.GitHub = AddTeamRoutes(s.Mux, pool, orgs.LocalDevice, app, logger)

	const create = `{"organizationName":"Studio","teamName":"Platform","ticketKey":"PLAT"}`
	first, other := s.Send(t, "a", "POST", "/v1/orgs", create, 200), s.Send(t, "c", "POST", "/v1/orgs", create, 200)
	s.Path, s.OtherPath = "/v1/teams/"+first["selectedTeamId"].(string), "/v1/teams/"+other["selectedTeamId"].(string)
	code := s.Send(t, "a", "POST", s.Path+"/invites", "", 200)["code"].(string)
	s.Send(t, "b", "POST", "/v1/invites/accept", `{"code":"`+code+`"}`, 200)
	org := func(o Object) string { return o["organizations"].([]any)[0].(Object)["id"].(string) }
	user := func(device, org string) string {
		for _, m := range s.Send(t, device, "GET", "/v1/orgs/"+org+"/members", "", 200)["members"].([]any) {
			if m := m.(Object); m["isCurrentUser"] == true {
				return m["userId"].(string)
			}
		}
		t.Fatal("missing current user")
		return ""
	}
	s.Org = org(first)
	s.UserA, s.UserB, s.Outsider = user("a", s.Org), user("b", s.Org), user("c", org(other))
	return s
}

// AddTeamRoutes connects every module, like the real server does.
func AddTeamRoutes(mux *http.ServeMux, pool *pgxpool.Pool, signIn httpapi.SignIn, app *githubapp.Client, logger *slog.Logger) *github.Service {
	orgService, taskService := orgs.NewService(pool), tasks.NewService(pool, github.PullRequests{}, projects.Named{}, inbox.Notifier{})
	githubService := github.NewService(pool, app, taskService, logger)
	router := &httpapi.Router{Mux: mux, SignIn: signIn, FindUser: orgService.FindUser, Logger: logger}
	orgs.Register(router, orgService)
	tasks.Register(router, taskService)
	github.Register(router, githubService)
	notes.Register(router, notes.NewService(pool))
	comments.Register(router, comments.NewService(pool, inbox.Notifier{}))
	cycles.Register(router, cycles.NewService(pool))
	inbox.Register(router, inbox.NewService(pool))
	projects.Register(router, projects.NewService(pool))
	changefeed.Register(router, pool, map[string]changefeed.Loader{
		tasks.Kind:       changefeed.Items(taskService.Load),
		tasks.StatusKind: changefeed.Items(tasks.LoadStatuses),
		tasks.LabelKind:  changefeed.Items(tasks.LoadLabels),
		comments.Kind:    changefeed.Items(comments.Load),
		cycles.Kind:      changefeed.Items(cycles.Load),
		projects.Kind:    changefeed.Items(projects.Load),
		notes.Kind:       changefeed.Items(notes.Load),
	})
	return githubService
}

// ID is a readable UUID for an item in a test.
func ID(n int) string { return fmt.Sprintf("00000000-0000-4000-8000-%012d", n) }

// NewTask is the body that creates a task. Extra fields start with a comma.
func NewTask(id int, extra string) string {
	return fmt.Sprintf(`{"id":%q,"title":"Task %d","statusId":"todo","rank":"n"%s}`, ID(id), id, extra)
}

// NewNote is the body that creates a note. Extra fields start with a comma.
func NewNote(id int, extra string) string {
	return fmt.Sprintf(`{"id":%q,"folder":"Platform"%s}`, ID(id), extra)
}

// NewOp is an Idempotency-Key that was not used before.
func (s *Team) NewOp() string { return ID(900000 + int(s.operations.Add(1))) }

// Do is safe to call from several goroutines.
func (s *Team) Do(device, method, path, op, body string) *httptest.ResponseRecorder {
	req := httptest.NewRequestWithContext(s.Ctx, method, path, strings.NewReader(body))
	req.Header.Set("Authorization", "Bearer "+strings.Repeat(device, 64))
	req.Header.Set("Idempotency-Key", op)
	rec := httptest.NewRecorder()
	s.Mux.ServeHTTP(rec, req)
	return rec
}

func (s *Team) SendOp(t *testing.T, device, method, path, op, body string, status int) Object {
	t.Helper()
	rec := s.Do(device, method, path, op, body)
	if rec.Code != status {
		t.Fatalf("%s %s %s returned %d, want %d: %s", method, path, body, rec.Code, status, rec.Body)
	}
	result := Object{}
	if rec.Body.Len() > 0 {
		if err := json.Unmarshal(rec.Body.Bytes(), &result); err != nil {
			t.Fatal(err)
		}
	}
	return result
}

// Send is SendOp with a new operation each time.
func (s *Team) Send(t *testing.T, device, method, path, body string, status int) Object {
	t.Helper()
	return s.SendOp(t, device, method, path, s.NewOp(), body, status)
}

// Expect compares only the fields in want.
func Expect(t *testing.T, item, want Object) {
	t.Helper()
	for key, value := range want {
		if got, ok := item[key]; !ok || !reflect.DeepEqual(got, value) {
			t.Fatalf("%s is %v, want %v", key, got, value)
		}
	}
}
