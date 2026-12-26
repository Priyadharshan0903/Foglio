package tasks_test

import (
	"fmt"
	"testing"

	"github.com/Priyadharshan0903/Foglio/server/internal/testkit"
)

func TestTrash(t *testing.T) {
	s := testkit.NewTeam(t)
	tasks := s.Path + "/tasks"
	path := func(n int) string { return tasks + "/" + testkit.ID(n) }
	trash := func(device string) (ids []string) {
		t.Helper()
		for _, task := range s.Send(t, device, "GET", tasks+"/trash", "", 200)["tasks"].([]any) {
			task := task.(testkit.Object)
			if task["trashedAt"] == nil {
				t.Fatal("a task in the trash has the time it went there")
			}
			ids = append(ids, task["id"].(string))
		}
		return ids
	}
	const story, child, blocked = 1, 2, 3
	s.Send(t, "a", "POST", tasks, testkit.NewTask(story, `,"type":"story","labels":["ui"]`), 200)
	s.Send(t, "a", "POST", tasks, testkit.NewTask(child, `,"parentId":"`+testkit.ID(story)+`"`), 200)
	s.Send(t, "a", "POST", tasks, testkit.NewTask(blocked, `,"blockedBy":["`+testkit.ID(story)+`"]`), 200)
	if len(trash("a")) != 0 {
		t.Fatal("the trash starts empty")
	}

	s.Send(t, "a", "DELETE", path(story)+"?permanent=true", "", 409)
	s.Send(t, "a", "DELETE", path(story)+"?permanent=yes", "", 400)
	s.Send(t, "c", "DELETE", path(story), "", 403)
	last := s.Send(t, "a", "GET", s.Path+"/changes", "", 200)["cursor"].(float64)
	op := s.NewOp()
	for range 2 {
		s.SendOp(t, "a", "DELETE", path(story), op, "", 204)
	}
	if ids := trash("b"); len(ids) != 1 || ids[0] != testkit.ID(story) {
		t.Fatalf("a teammate must find it in the trash: %v", ids)
	}

	// An app from before the trash sees a deleted task, and cannot change or link to it.
	page := s.Send(t, "b", "GET", fmt.Sprintf("%s/changes?after=%.0f", s.Path, last), "", 200)["changes"].([]any)
	if _, sent := page[0].(testkit.Object)["task"]; len(page) != 1 || sent {
		t.Fatalf("a task in the trash must look deleted: %v", page)
	}
	s.Send(t, "b", "PATCH", path(story), `{"title":"Too late"}`, 404)
	s.Send(t, "b", "DELETE", path(story), "", 404)
	s.Send(t, "b", "POST", tasks, testkit.NewTask(story, ""), 409)
	for _, body := range []string{`"parentId":"` + testkit.ID(story) + `"`, `"blockedBy":["` + testkit.ID(story) + `"]`} {
		s.Send(t, "b", "POST", tasks, testkit.NewTask(9, `,`+body), 400)
	}

	// Links to it are hidden but kept, whatever happens to those tasks in the meantime.
	testkit.Expect(t, s.Send(t, "b", "PATCH", path(child), `{"title":"Edited"}`, 200), testkit.Object{"parentId": nil})
	testkit.Expect(t, s.Send(t, "b", "PATCH", path(blocked), `{"blockedBy":["`+testkit.ID(child)+`"]}`, 200), testkit.Object{"blockedBy": []any{testkit.ID(child)}})

	s.Send(t, "c", "POST", path(story)+"/restore", "", 403)
	s.Send(t, "c", "GET", tasks+"/trash", "", 403)
	s.Send(t, "b", "POST", path(child)+"/restore", "", 404)
	last = s.Send(t, "a", "GET", s.Path+"/changes", "", 200)["cursor"].(float64)
	op = s.NewOp()
	for range 2 {
		testkit.Expect(t, s.SendOp(t, "b", "POST", path(story)+"/restore", op, "", 200),
			testkit.Object{"title": "Task 1", "ticketNumber": 1.0, "labels": []any{"ui"}, "trashedAt": nil, "version": 3.0})
	}
	restored := map[string]testkit.Object{}
	for _, change := range s.Send(t, "a", "GET", fmt.Sprintf("%s/changes?after=%.0f", s.Path, last), "", 200)["changes"].([]any) {
		task := change.(testkit.Object)["task"].(testkit.Object)
		restored[task["id"].(string)] = task
	}
	if len(restored) != 3 {
		t.Fatalf("the task and the two that show it must be sent again: %v", restored)
	}
	testkit.Expect(t, restored[testkit.ID(child)], testkit.Object{"parentId": testkit.ID(story)})
	testkit.Expect(t, restored[testkit.ID(blocked)], testkit.Object{"blockedBy": []any{testkit.ID(story), testkit.ID(child)}})
	if len(trash("a")) != 0 {
		t.Fatal("a restored task leaves the trash")
	}
	if got := latest(t, s, story, s.UserB)["trashed"]; got != [2]any{true, false} {
		t.Fatalf("history must show the restore, got %v", got)
	}

	s.Send(t, "a", "DELETE", path(story), "", 204)
	op = s.NewOp()
	for range 2 {
		s.SendOp(t, "b", "DELETE", path(story)+"?permanent=true", op, "", 204)
	}
	s.Send(t, "b", "POST", path(story)+"/restore", "", 404)
	s.Send(t, "b", "DELETE", path(story)+"?permanent=true", "", 404)
	s.Send(t, "b", "GET", path(story)+"/history", "", 404)
	s.Send(t, "a", "POST", tasks, testkit.NewTask(story, ""), 409)
}

// While a story or its sub-item is in the trash, the other one can change so that they no
// longer fit together.
func TestRestoreFollowsSubtaskRule(t *testing.T) {
	s := testkit.NewTeam(t)
	tasks := s.Path + "/tasks"
	path := func(n int) string { return tasks + "/" + testkit.ID(n) }
	add := func(story, child int) {
		t.Helper()
		s.Send(t, "a", "POST", tasks, testkit.NewTask(story, `,"type":"story"`), 200)
		s.Send(t, "a", "POST", tasks, testkit.NewTask(child, `,"parentId":"`+testkit.ID(story)+`"`), 200)
	}
	add(1, 2)
	s.Send(t, "a", "DELETE", path(2), "", 204)
	s.Send(t, "a", "PATCH", path(1), `{"type":"task"}`, 200)
	testkit.Expect(t, s.Send(t, "a", "POST", path(2)+"/restore", "", 200), testkit.Object{"parentId": nil})
	testkit.Expect(t, s.Send(t, "a", "PATCH", path(1), `{"type":"story"}`, 200), testkit.Object{"type": "story"})
	testkit.Expect(t, s.Send(t, "a", "PATCH", path(2), `{"rank":"q"}`, 200), testkit.Object{"parentId": nil})

	add(3, 4)
	s.Send(t, "a", "DELETE", path(3), "", 204)
	s.Send(t, "a", "PATCH", path(4), `{"type":"story"}`, 200)
	s.Send(t, "a", "POST", path(3)+"/restore", "", 200)
	testkit.Expect(t, s.Send(t, "a", "PATCH", path(4), `{"rank":"q"}`, 200), testkit.Object{"type": "story", "parentId": nil})
}

func TestTrashIsLimited(t *testing.T) {
	s := testkit.NewTeam(t)
	if _, err := s.Pool.Exec(s.Ctx, `INSERT INTO tasks (team_id, id, ticket_number, title, status_id, rank, type, priority, trashed_at)
		SELECT t.id, gen_random_uuid(), n, 'Old ' || n, 'todo', 'n', 'task', 0, now() + n * interval '1 minute'
		FROM teams t, generate_series(1, 205) n WHERE t.id = $1`, s.Path[len("/v1/teams/"):]); err != nil {
		t.Fatal(err)
	}
	trash := s.Send(t, "a", "GET", s.Path+"/tasks/trash", "", 200)
	found := trash["tasks"].([]any)
	if len(found) != 200 || trash["hasMore"] != true || found[0].(testkit.Object)["title"] != "Old 205" {
		t.Fatalf("want the 200 newest and more, got %d", len(found))
	}
}
