package tasks_test

import (
	"errors"
	"fmt"
	"reflect"
	"strings"
	"testing"

	"github.com/Priyadharshan0903/Foglio/server/internal/modules/tasks"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database"
	"github.com/Priyadharshan0903/Foglio/server/internal/testkit"
	"github.com/jackc/pgx/v5/pgtype"
)

// history returns the entries of the task's first page, newest first.
func history(t *testing.T, s *testkit.Team, device string, task int) []any {
	t.Helper()
	return s.Send(t, device, "GET", s.Path+"/tasks/"+testkit.ID(task)+"/history", "", 200)["history"].([]any)
}

// latest checks who made the newest entry and returns its changes by field.
func latest(t *testing.T, s *testkit.Team, task int, actor string) map[string][2]any {
	t.Helper()
	entry := history(t, s, "a", task)[0].(testkit.Object)
	testkit.Expect(t, entry, testkit.Object{"action": "edited", "actorId": actor})
	changes := map[string][2]any{}
	for _, raw := range entry["changes"].([]any) {
		change := raw.(testkit.Object)
		changes[change["field"].(string)] = [2]any{change["old"], change["new"]}
	}
	return changes
}

func TestTaskHistory(t *testing.T) {
	s := testkit.NewTeam(t)
	tasks := s.Path + "/tasks"
	one := tasks + "/" + testkit.ID(1)
	s.Send(t, "a", "POST", tasks, testkit.NewTask(1, ""), 200)
	for id := 2; id <= 3; id++ {
		s.Send(t, "a", "POST", tasks, testkit.NewTask(id, `,"type":"story"`), 200)
	}
	created := history(t, s, "b", 1)
	if len(created) != 1 {
		t.Fatalf("a new task has one entry: %v", created)
	}
	testkit.Expect(t, created[0].(testkit.Object), testkit.Object{"seq": 1.0, "action": "created", "actorId": s.UserA, "changes": []any{}})

	ticket := func(id int) testkit.Object {
		return testkit.Object{"id": testkit.ID(id), "ticketNumber": float64(id)}
	}
	for _, c := range []struct {
		body string
		want map[string][2]any
	}{
		{`{"title":"Search","type":"bug","priority":2}`, map[string][2]any{"title": {"Task 1", "Search"}, "type": {"task", "bug"}, "priority": {0.0, 2.0}}},
		{`{"statusId":"done","rank":"z"}`, map[string][2]any{"status": {testkit.Object{"id": "todo", "name": "To do"}, testkit.Object{"id": "done", "name": "Done"}}}},
		{`{"project":"Website","estimate":3}`, map[string][2]any{"project": {nil, "Website"}, "estimate": {nil, 3.0}}},
		{`{"project":null,"estimate":null}`, map[string][2]any{"project": {"Website", nil}, "estimate": {3.0, nil}}},
		{`{"assigneeId":"` + s.UserA + `"}`, map[string][2]any{"assignee": {nil, s.UserA}}},
		{`{"labels":["ui","api"]}`, map[string][2]any{"labels": {[]any{}, []any{"api", "ui"}}}},
		{`{"dueAt":"2026-12-31T05:30:00+05:30"}`, map[string][2]any{"dueAt": {nil, "2026-12-31T00:00:00Z"}, "dueOn": {nil, "2026-12-31"}}},
		{`{"parentId":"` + testkit.ID(2) + `"}`, map[string][2]any{"parent": {nil, ticket(2)}}},
		{`{"parentId":"` + testkit.ID(3) + `"}`, map[string][2]any{"parent": {ticket(2), ticket(3)}}},
		{`{"blockedBy":["` + testkit.ID(3) + `","` + testkit.ID(2) + `"]}`, map[string][2]any{"blockedBy": {[]any{}, []any{ticket(2), ticket(3)}}}},
		{`{"blockedBy":["` + testkit.ID(2) + `"]}`, map[string][2]any{"blockedBy": {[]any{ticket(2), ticket(3)}, []any{ticket(2)}}}},
		{`{"description":"Private","baseVersion":99}`, map[string][2]any{"description": {nil, nil}}},
	} {
		s.Send(t, "b", "PATCH", one, c.body, 200)
		if got := latest(t, s, 1, s.UserB); !reflect.DeepEqual(got, c.want) {
			t.Fatalf("%s gave %v, want %v", c.body, got, c.want)
		}
	}
	if len(history(t, s, "a", 2)) != 1 {
		t.Fatal("an edit must not appear on another task")
	}

	// A renamed status keeps the name it had, and a deleted task its ticket number.
	if _, err := s.Pool.Exec(s.Ctx, "UPDATE statuses SET name = 'Shipped' WHERE id = 'done'"); err != nil {
		t.Fatal(err)
	}
	s.Send(t, "a", "DELETE", tasks+"/"+testkit.ID(3), "", 204)
	body := s.Do("a", "GET", one+"/history", s.NewOp(), "").Body.String()
	if !strings.Contains(body, `"Done"`) || strings.Contains(body, "Shipped") || !strings.Contains(body, testkit.ID(3)) || strings.Contains(body, "Private") {
		t.Fatalf("history must keep old names and leave out the description: %s", body)
	}
}

func TestHistoryLeavesOutWhatIsNotAnEdit(t *testing.T) {
	s := testkit.NewTeam(t)
	one := s.Path + "/tasks/" + testkit.ID(1)
	s.Send(t, "a", "POST", s.Path+"/tasks", testkit.NewTask(1, `,"labels":["ui","api"],"dueAt":"2026-12-31T00:00:00Z"`), 200)

	for _, body := range []string{
		`{"title":"Task 1"}`, `{}`, `{"rank":"z"}`, `{"labels":["api","ui"]}`, `{"dueAt":"2026-12-31T05:30:00+05:30"}`, `{"description":""}`,
	} {
		s.Send(t, "a", "PATCH", one, body, 200)
	}
	for _, refused := range []struct {
		body   string
		status int
	}{
		{`{"title":"Lost","priority":9}`, 400}, {`{"title":"Lost","blockedBy":["` + testkit.ID(404) + `"]}`, 400},
		{`{"title":"Lost","description":"B"}`, 400}, {`{"title":"Lost","assigneeId":"` + s.Outsider + `"}`, 400},
	} {
		s.Send(t, "a", "PATCH", one, refused.body, refused.status)
	}
	if entries := history(t, s, "a", 1); len(entries) != 1 {
		t.Fatalf("only the creation belongs here: %v", entries)
	}

	// News about a pull request makes other Macs fetch the task, but nobody edited it.
	var team, task pgtype.UUID
	if err := errors.Join(team.Scan(strings.TrimPrefix(s.Path, "/v1/teams/")), task.Scan(testkit.ID(1))); err != nil {
		t.Fatal(err)
	}
	if err := tasks.RecordChanges(s.Ctx, database.New(s.Pool), team, pgtype.UUID{}, []pgtype.UUID{task}); err != nil {
		t.Fatal(err)
	}

	op := s.NewOp()
	for range 2 {
		s.SendOp(t, "a", "PATCH", one, op, `{"title":"Once"}`, 200)
	}
	if entries := history(t, s, "a", 1); len(entries) != 2 {
		t.Fatalf("a repeated request adds nothing: %v", entries)
	}
}

func TestHistoryPages(t *testing.T) {
	s := testkit.NewTeam(t)
	tasks := s.Path + "/tasks"
	one := tasks + "/" + testkit.ID(1)
	s.Send(t, "a", "POST", tasks, testkit.NewTask(1, ""), 200)
	for i := range 60 {
		s.Send(t, "a", "PATCH", one, fmt.Sprintf(`{"title":"Title %d"}`, i), 200)
	}
	first := s.Send(t, "a", "GET", one+"/history", "", 200)
	entries := first["history"].([]any)
	if len(entries) != 50 || first["hasMore"] != true || entries[0].(testkit.Object)["seq"] != 61.0 {
		t.Fatalf("the first page must hold the newest 50 and say there are more: %d %v", len(entries), first["hasMore"])
	}
	second := s.Send(t, "a", "GET", fmt.Sprintf("%s/history?before=%.0f", one, entries[49].(testkit.Object)["seq"]), "", 200)
	rest := second["history"].([]any)
	if len(rest) != 11 || second["hasMore"] != false || rest[0].(testkit.Object)["seq"] != 11.0 || rest[10].(testkit.Object)["action"] != "created" {
		t.Fatalf("the last page must continue where the first stopped and end with the creation: %v", second)
	}
	end := s.Send(t, "a", "GET", one+"/history?before=1", "", 200)
	testkit.Expect(t, end, testkit.Object{"history": []any{}, "hasMore": false})
	for _, before := range []string{"0", "-1", "x", "1.5"} {
		s.Send(t, "a", "GET", one+"/history?before="+before, "", 400)
	}
}

func TestHistoryAccessAndDeletion(t *testing.T) {
	s := testkit.NewTeam(t)
	tasks := s.Path + "/tasks"
	one := tasks + "/" + testkit.ID(1)
	for id := 1; id <= 2; id++ {
		s.Send(t, "a", "POST", tasks, testkit.NewTask(id, ""), 200)
		s.Send(t, "a", "PATCH", tasks+"/"+testkit.ID(id), `{"title":"Secret"}`, 200)
	}
	s.Send(t, "c", "GET", one+"/history", "", 403)
	s.Send(t, "", "GET", one+"/history", "", 401)
	s.Send(t, "c", "GET", s.OtherPath+"/tasks/"+testkit.ID(1)+"/history", "", 404)
	s.Send(t, "a", "GET", tasks+"/"+testkit.ID(404)+"/history", "", 404)
	s.Send(t, "a", "GET", tasks+"/x/history", "", 400)

	// The trash keeps the history. After a permanent delete, what the task used to say goes as well.
	s.Send(t, "a", "DELETE", one, "", 204)
	if len(history(t, s, "b", 1)) != 3 {
		t.Fatal("a task in the trash keeps its history")
	}
	s.Send(t, "a", "DELETE", one+"?permanent=true", "", 204)
	s.Send(t, "a", "GET", one+"/history", "", 404)
	var events int
	if err := s.Pool.QueryRow(s.Ctx, "SELECT count(*) FROM task_events").Scan(&events); err != nil || events != 1 {
		t.Fatalf("only the other task's event may be left, not %d: %v", events, err)
	}
	if len(history(t, s, "b", 2)) != 2 {
		t.Fatal("the other task keeps its history")
	}
}
