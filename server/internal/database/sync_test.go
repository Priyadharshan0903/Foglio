package database_test

import (
	"context"
	"encoding/json"
	"fmt"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"reflect"
	"strings"
	"sync"
	"testing"

	"github.com/Priyadharshan0903/Foglio/server/internal/database"
	"github.com/Priyadharshan0903/Foglio/server/internal/githubapp"
	"github.com/Priyadharshan0903/Foglio/server/internal/httpapi"
	"github.com/jackc/pgx/v5/pgxpool"
)

type object = map[string]any

// syncTeam is a team where devices a and b are members and c belongs elsewhere.
type syncTeam struct {
	ctx            context.Context
	pool           *pgxpool.Pool
	mux            http.Handler
	org, path      string
	otherPath      string
	userA, userB   string
	outsider       string
	github         *httpapi.GitHub
	operations     int
	operationsLock sync.Mutex
}

func newSyncTeam(t *testing.T) *syncTeam {
	t.Helper()
	return newSyncTeamWith(t, nil)
}

func newSyncTeamWith(t *testing.T, app *githubapp.Client) *syncTeam {
	t.Helper()
	ctx, pool := testDatabase(t)
	if err := database.Migrate(ctx, pool); err != nil {
		t.Fatal(err)
	}
	mux := http.NewServeMux()
	github := httpapi.NewGitHub(pool, app, slog.Default())
	httpapi.RegisterLocalWorkspaces(mux, pool, github, slog.Default())
	send := workspaceClient(t, mux)
	const create = `{"organizationName":"Studio","teamName":"Platform","ticketKey":"PLAT"}`
	first := send("a", "POST", "/v1/orgs", create, 200)
	other := send("c", "POST", "/v1/orgs", create, 200)
	team := "/v1/teams/" + first.SelectedTeamID
	send("b", "POST", "/v1/invites/accept", `{"code":"`+send("a", "POST", team+"/invites", "", 200).Code+`"}`, 200)
	s := &syncTeam{ctx: ctx, pool: pool, github: github, mux: mux, org: first.Organizations[0].ID, path: team, otherPath: "/v1/teams/" + other.SelectedTeamID}
	user := func(device, org string) string {
		for _, m := range send(device, "GET", "/v1/orgs/"+org+"/members", "", 200).Members {
			if m.IsCurrentUser {
				return m.UserID
			}
		}
		t.Fatal("missing current user")
		return ""
	}
	s.userA, s.userB, s.outsider = user("a", s.org), user("b", s.org), user("c", other.Organizations[0].ID)
	return s
}

func testID(n int) string { return fmt.Sprintf("00000000-0000-4000-8000-%012d", n) }

func (s *syncTeam) newOp() string {
	s.operationsLock.Lock()
	defer s.operationsLock.Unlock()
	s.operations++
	return testID(900000 + s.operations)
}

func (s *syncTeam) do(device, method, path, op, body string) *httptest.ResponseRecorder {
	req := httptest.NewRequest(method, path, strings.NewReader(body))
	req.Header.Set("Authorization", "Bearer "+strings.Repeat(device, 64))
	req.Header.Set("Idempotency-Key", op)
	rec := httptest.NewRecorder()
	s.mux.ServeHTTP(rec, req)
	return rec
}

func (s *syncTeam) sendOp(t *testing.T, device, method, path, op, body string, status int) object {
	t.Helper()
	rec := s.do(device, method, path, op, body)
	if rec.Code != status {
		t.Fatalf("%s %s %s returned %d, want %d: %s", method, path, body, rec.Code, status, rec.Body)
	}
	result := object{}
	if rec.Body.Len() > 0 {
		if err := json.Unmarshal(rec.Body.Bytes(), &result); err != nil {
			t.Fatal(err)
		}
	}
	return result
}

func (s *syncTeam) send(t *testing.T, device, method, path, body string, status int) object {
	t.Helper()
	return s.sendOp(t, device, method, path, s.newOp(), body, status)
}

func expect(t *testing.T, item object, want object) {
	t.Helper()
	for key, value := range want {
		if got, ok := item[key]; !ok || !reflect.DeepEqual(got, value) {
			t.Fatalf("%s is %v, want %v", key, got, value)
		}
	}
}

func newTask(id int, extra string) string {
	return fmt.Sprintf(`{"id":%q,"title":"Task %d","statusId":"todo","rank":"n"%s}`, testID(id), id, extra)
}

func TestTasks(t *testing.T) {
	s := newSyncTeam(t)
	tasks := s.path + "/tasks"
	one, two, three := tasks+"/"+testID(1), tasks+"/"+testID(2), tasks+"/"+testID(3)

	columns := s.send(t, "b", "GET", s.path+"/statuses", "", 200)["statuses"].([]any)
	if len(columns) != 4 || columns[2].(object)["category"] != "inProgress" {
		t.Fatalf("a new team needs the default columns: %v", columns)
	}

	createOp := s.newOp()
	first := s.sendOp(t, "a", "POST", tasks, createOp, newTask(1, ""), 200)
	expect(t, first, object{"id": testID(1), "ticketNumber": 1.0, "version": 1.0, "type": "task", "priority": 0.0, "description": "",
		"labels": []any{}, "blockedBy": []any{}, "assigneeId": nil, "completedAt": nil, "parentId": nil})
	s.sendOp(t, "a", "POST", tasks, createOp, newTask(1, ""), 200)
	s.sendOp(t, "a", "POST", tasks, createOp, newTask(2, ""), 409)
	s.send(t, "a", "POST", tasks, newTask(1, ""), 409)
	expect(t, s.send(t, "b", "POST", tasks, newTask(2, `,"parentId":"`+testID(1)+`","blockedBy":["`+testID(1)+`"]`), 200),
		object{"ticketNumber": 2.0, "parentId": testID(1), "blockedBy": []any{testID(1)}})

	for _, c := range []struct{ method, path, body string }{
		{"GET", s.path + "/changes", ""}, {"GET", s.path + "/statuses", ""}, {"POST", tasks, newTask(9, "")},
		{"PATCH", one, `{"title":"Taken"}`}, {"DELETE", one, ""},
	} {
		s.send(t, "c", c.method, c.path, c.body, 403)
		s.send(t, "", c.method, c.path, c.body, 401)
	}
	s.send(t, "c", "PATCH", s.otherPath+"/tasks/"+testID(1), `{"title":"Taken"}`, 404)
	s.send(t, "c", "POST", s.otherPath+"/tasks", newTask(9, `,"parentId":"`+testID(1)+`"`), 400)

	for _, body := range []string{
		`{}`, `{"id":null,"title":"x","statusId":"todo","rank":"n"}`, newTask(9, `,"ticketNumber":7`), newTask(9, `,"title":" "`),
		newTask(9, `,"title":"a\u0000b"`), newTask(9, `,"title":null`), newTask(9, `,"labels":null`), newTask(9, `,"rank":"a-b"`),
		newTask(9, `,"rank":""`), newTask(9, `,"type":"epic"`), newTask(9, `,"priority":5`), newTask(9, `,"estimate":-1`),
		newTask(9, `,"statusId":"missing"`), newTask(9, `,"parentId":"`+testID(9)+`"`), newTask(9, `,"parentId":"`+testID(404)+`"`),
		newTask(9, `,"blockedBy":["`+testID(9)+`"]`), newTask(9, `,"blockedBy":["`+testID(404)+`"]`),
		newTask(9, `,"blockedBy":["`+testID(1)+`","`+testID(1)+`"]`), newTask(9, `,"assigneeId":"`+s.outsider+`"`),
		newTask(9, `,"description":"`+strings.Repeat("x", 262_145)+`"`),
	} {
		s.send(t, "a", "POST", tasks, body, 400)
	}
	s.sendOp(t, "a", "POST", tasks, "", newTask(9, ""), 400)
	expect(t, s.send(t, "a", "POST", tasks, newTask(3, ""), 200), object{"ticketNumber": 3.0})

	// Different fields from two people both stay. The later write to one field wins.
	s.send(t, "a", "PATCH", one, `{"title":"Search","labels":["ui"],"dueAt":"2026-12-31T00:00:00Z"}`, 200)
	s.send(t, "b", "PATCH", one, `{"priority":2,"assigneeId":"`+s.userB+`"}`, 200)
	expect(t, s.send(t, "b", "PATCH", one, `{"title":"Find"}`, 200), object{"title": "Find", "labels": []any{"ui"},
		"priority": 2.0, "assigneeId": s.userB, "dueAt": "2026-12-31T00:00:00Z", "version": 4.0})
	expect(t, s.send(t, "a", "PATCH", one, `{"dueAt":null,"labels":[]}`, 200), object{"dueAt": nil, "labels": []any{}, "title": "Find"})
	s.send(t, "a", "PATCH", one, `{"title":null}`, 400)

	s.send(t, "a", "PATCH", one, `{"description":"A"}`, 400)
	expect(t, s.send(t, "a", "PATCH", one, `{"description":"A","baseVersion":5}`, 200), object{"version": 6.0})
	s.send(t, "b", "PATCH", one, `{"description":"B","title":"Lost","baseVersion":5}`, 412)
	s.send(t, "b", "PATCH", one, `{"description":"A","rank":"p","baseVersion":5}`, 200)
	expect(t, s.send(t, "b", "PATCH", one, `{"description":"B","baseVersion":6}`, 200), object{"description": "B", "title": "Find", "rank": "p"})

	done := s.send(t, "a", "PATCH", one, `{"statusId":"done"}`, 200)["completedAt"]
	if done == nil {
		t.Fatal("moving to Done must set the completion time")
	}
	expect(t, s.send(t, "a", "PATCH", one, `{"rank":"q"}`, 200), object{"completedAt": done})
	expect(t, s.send(t, "a", "PATCH", one, `{"statusId":"todo"}`, 200), object{"completedAt": nil})

	s.send(t, "a", "PATCH", one, `{"parentId":"`+testID(2)+`"}`, 400)
	s.send(t, "a", "PATCH", one, `{"blockedBy":["`+testID(2)+`"]}`, 400)
	s.send(t, "a", "PATCH", three, `{"blockedBy":["`+testID(2)+`"]}`, 200)
	s.send(t, "a", "PATCH", one, `{"blockedBy":["`+testID(3)+`"]}`, 400)
	s.send(t, "a", "PATCH", one, `{"parentId":"`+testID(3)+`"}`, 200)

	// Leaving the team keeps the assignment, and the task stays editable.
	workspaceClient(t, s.mux)("a", "DELETE", "/v1/orgs/"+s.org+"/members/"+s.userB, "", 204)
	s.send(t, "b", "GET", s.path+"/changes", "", 403)
	expect(t, s.send(t, "a", "PATCH", one, `{"title":"Kept"}`, 200), object{"assigneeId": s.userB})
	s.send(t, "a", "PATCH", three, `{"assigneeId":"`+s.userB+`"}`, 400)

	deleteOp := s.newOp()
	s.sendOp(t, "a", "DELETE", one, deleteOp, "", 204)
	s.sendOp(t, "a", "DELETE", one, deleteOp, "", 204)
	s.send(t, "a", "DELETE", one, "", 404)
	s.send(t, "a", "PATCH", one, `{"title":"Back"}`, 404)
	s.sendOp(t, "a", "POST", tasks, createOp, newTask(1, ""), 404)
	s.send(t, "a", "POST", tasks, newTask(1, ""), 409)
	expect(t, s.send(t, "a", "PATCH", two, `{"rank":"r"}`, 200), object{"parentId": nil, "blockedBy": []any{}})
	expect(t, s.send(t, "a", "POST", tasks, newTask(4, ""), 200), object{"ticketNumber": 4.0})
}

func TestChangeFeed(t *testing.T) {
	s := newSyncTeam(t)
	tasks := s.path + "/tasks"
	expect(t, s.send(t, "a", "GET", s.path+"/changes", "", 200), object{"changes": []any{}, "cursor": 0.0, "hasMore": false})
	for _, after := range []string{"-1", "x", "1.5"} {
		s.send(t, "a", "GET", s.path+"/changes?after="+after, "", 400)
	}
	s.send(t, "a", "GET", s.path+"/changes?after=1", "", 409)

	// Many writers at once, while a reader follows the feed. Nothing may be skipped.
	const writers, each = 6, 20
	var wg sync.WaitGroup
	failures := make(chan string, writers*each)
	for w := range writers {
		wg.Go(func() {
			for i := range each {
				if rec := s.do([]string{"a", "b"}[w%2], "POST", tasks, s.newOp(), newTask(1000+w*each+i, "")); rec.Code != 200 {
					failures <- rec.Body.String()
				}
			}
		})
	}
	finished := make(chan struct{})
	go func() { wg.Wait(); close(finished) }()
	seen, tickets := map[string]bool{}, map[float64]bool{}
	cursor, last := 0.0, false
	for {
		page := s.send(t, "b", "GET", fmt.Sprintf("%s/changes?after=%.0f", s.path, cursor), "", 200)
		for _, raw := range page["changes"].([]any) {
			item := raw.(object)
			if item["seq"].(float64) <= cursor {
				t.Fatal("the feed went backwards")
			}
			seen[item["id"].(string)] = true
			tickets[item["task"].(object)["ticketNumber"].(float64)] = true
			cursor = item["seq"].(float64)
		}
		if last && page["hasMore"] == false {
			break
		}
		select {
		case <-finished:
			last = true
		default:
		}
	}
	close(failures)
	for failure := range failures {
		t.Fatal(failure)
	}
	if len(seen) != writers*each || len(tickets) != writers*each {
		t.Fatalf("reader got %d tasks and %d ticket numbers, want %d", len(seen), len(tickets), writers*each)
	}
	page := s.send(t, "a", "GET", s.path+"/changes", "", 200)
	if len(page["changes"].([]any)) != 100 || page["hasMore"] != true || page["cursor"] != 100.0 {
		t.Fatal("the first page must hold 100 changes and say there are more")
	}

	// A repeated operation adds nothing. An edited item appears once, with its latest state.
	target, op := tasks+"/"+testID(1000), s.newOp()
	for range 2 {
		s.sendOp(t, "a", "PATCH", target, op, `{"title":"Edited"}`, 200)
	}
	s.send(t, "a", "PATCH", target, `{"title":"Again"}`, 200)
	s.send(t, "a", "DELETE", tasks+"/"+testID(1001), "", 204)
	page = s.send(t, "b", "GET", fmt.Sprintf("%s/changes?after=%.0f", s.path, cursor), "", 200)
	changes := page["changes"].([]any)
	if len(changes) != 2 || page["cursor"] != cursor+3 {
		t.Fatalf("want one edit and one deletion: %v", page)
	}
	expect(t, changes[0].(object)["task"].(object), object{"title": "Again", "version": 3.0})
	expect(t, changes[1].(object), object{"id": testID(1001), "kind": "task"})
	if _, ok := changes[1].(object)["task"]; ok {
		t.Fatal("a deleted task must be sent without content")
	}

	// The same request sent several times at once is saved once.
	op = s.newOp()
	for range 5 {
		wg.Go(func() { s.do("a", "POST", tasks, op, newTask(5000, "")) })
	}
	wg.Wait()
	var rows int
	if err := s.pool.QueryRow(s.ctx, "SELECT count(*) FROM changes WHERE entity_id = $1", testID(5000)).Scan(&rows); err != nil || rows != 1 {
		t.Fatalf("a repeated create was saved %d times: %v", rows, err)
	}
}

// readerFunc runs code at the moment the server reads a request body.
type readerFunc func([]byte) (int, error)

func (f readerFunc) Read(p []byte) (int, error) { return f(p) }

func TestSlowUploadDoesNotBlockTheTeam(t *testing.T) {
	s := newSyncTeam(t)
	for path, item := range map[string]func(int, string) string{s.path + "/tasks": newTask, s.path + "/notes": newNote} {
		s.send(t, "a", "POST", path, item(1, ""), 200)

		body, other := strings.NewReader(`{"title":"Slow"}`), 0
		req := httptest.NewRequest("PATCH", path+"/"+testID(1), readerFunc(func(p []byte) (int, error) {
			if other == 0 {
				other = s.do("b", "POST", path, s.newOp(), item(2, "")).Code
			}
			return body.Read(p)
		}))
		req.Header.Set("Authorization", "Bearer "+strings.Repeat("a", 64))
		req.Header.Set("Idempotency-Key", s.newOp())
		rec := httptest.NewRecorder()
		s.mux.ServeHTTP(rec, req)
		if other != 200 || rec.Code != 200 {
			t.Fatalf("%s: a write during the upload returned %d and the upload returned %d, want 200 for both", path, other, rec.Code)
		}
		s.send(t, "a", "PATCH", path+"/"+testID(1), `{"title":"`+strings.Repeat("x", 2<<20)+`"}`, 400)
	}
}

// The old server can still create teams between the migration and the new release,
// so teams added with plain SQL before and after migration 00005 both need columns.
func TestEveryTeamGetsStatuses(t *testing.T) {
	ctx, pool := testDatabase(t)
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
	if err := database.Migrate(ctx, pool); err != nil {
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
		if err := database.Migrate(ctx, pool); err != nil {
			t.Fatal(err)
		}
	}
}
