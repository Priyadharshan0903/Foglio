package tasks_test

import (
	"net/http"
	"strings"
	"sync"
	"testing"

	"github.com/Priyadharshan0903/Foglio/server/internal/testkit"
)

func TestSubtasks(t *testing.T) {
	s := testkit.NewTeam(t)
	tasks := s.Path + "/tasks"
	path := func(n int) string { return tasks + "/" + testkit.ID(n) }
	under := func(n int) string { return `"parentId":"` + testkit.ID(n) + `"` }
	refused := func(method, path, body, reason string) {
		t.Helper()
		if message := s.Send(t, "b", method, path, body, 400)["message"].(string); !strings.Contains(message, reason) {
			t.Errorf("%s says %q, want %q", body, message, reason)
		}
	}
	const story, plain, bug, second, loose = 1, 2, 3, 4, 5
	s.Send(t, "a", "POST", tasks, testkit.NewTask(story, `,"type":"story"`), 200)
	s.Send(t, "a", "POST", tasks, testkit.NewTask(plain, `,`+under(story)), 200)
	s.Send(t, "a", "POST", tasks, testkit.NewTask(bug, `,"type":"bug",`+under(story)), 200)
	s.Send(t, "a", "POST", tasks, testkit.NewTask(second, `,"type":"story"`), 200)
	s.Send(t, "a", "POST", tasks, testkit.NewTask(loose, ""), 200)

	refused("POST", tasks, testkit.NewTask(9, `,"type":"story",`+under(story)), "A story has no parent")
	refused("POST", tasks, testkit.NewTask(9, `,`+under(plain)), "Only a story can have sub-items")
	refused("PATCH", path(second), `{`+under(story)+`}`, "A story has no parent")
	refused("PATCH", path(plain), `{"type":"story"}`, "A story has no parent")
	refused("PATCH", path(loose), `{`+under(plain)+`}`, "Only a story can have sub-items")
	refused("PATCH", path(story), `{"type":"task"}`, "This has sub-items")
	refused("PATCH", path(story), `{"type":"bug",`+under(second)+`}`, "This has sub-items")

	testkit.Expect(t, s.Send(t, "b", "PATCH", path(plain), `{`+under(second)+`}`, 200), testkit.Object{"parentId": testkit.ID(second)})
	s.Send(t, "b", "PATCH", path(bug), `{"parentId":null}`, 200)
	testkit.Expect(t, s.Send(t, "b", "PATCH", path(story), `{"type":"task",`+under(second)+`}`, 200), testkit.Object{"type": "task", "parentId": testkit.ID(second)})
	s.Send(t, "b", "DELETE", path(second), "", 204)
	testkit.Expect(t, s.Send(t, "b", "PATCH", path(plain), `{"rank":"r"}`, 200), testkit.Object{"parentId": nil})
}

// Libraries from before the rule can hold a task under a task.
func TestOlderSubtasksStayEditable(t *testing.T) {
	s := testkit.NewTeam(t)
	tasks := s.Path + "/tasks"
	for id := 1; id <= 3; id++ {
		s.Send(t, "a", "POST", tasks, testkit.NewTask(id, ""), 200)
	}
	if _, err := s.Pool.Exec(s.Ctx, "UPDATE tasks SET parent_id = $1 WHERE id = $2", testkit.ID(1), testkit.ID(2)); err != nil {
		t.Fatal(err)
	}
	child, parent := tasks+"/"+testkit.ID(2), tasks+"/"+testkit.ID(1)
	testkit.Expect(t, s.Send(t, "b", "PATCH", child, `{"title":"Renamed","statusId":"done","type":"task","parentId":"`+testkit.ID(1)+`"}`, 200),
		testkit.Object{"title": "Renamed", "parentId": testkit.ID(1)})
	s.Send(t, "b", "PATCH", parent, `{"title":"Renamed","type":"task"}`, 200)
	s.Send(t, "b", "PATCH", child, `{"type":"bug"}`, 400)
	s.Send(t, "b", "PATCH", parent, `{"type":"story"}`, 200)
	s.Send(t, "b", "PATCH", child, `{"type":"bug"}`, 200)
}

// Whoever comes second is refused, so a subtask never ends up under a plain task.
func TestSubtaskRace(t *testing.T) {
	s := testkit.NewTeam(t)
	tasks := s.Path + "/tasks"
	for n := range 10 {
		story, child := 10+n, 50+n
		s.Send(t, "a", "POST", tasks, testkit.NewTask(story, `,"type":"story"`), 200)
		codes := make([]int, 2)
		var both sync.WaitGroup
		both.Go(func() {
			codes[0] = s.Do("a", "POST", tasks, testkit.ID(1000+n), testkit.NewTask(child, `,"parentId":"`+testkit.ID(story)+`"`)).Code
		})
		both.Go(func() {
			codes[1] = s.Do("b", "PATCH", tasks+"/"+testkit.ID(story), testkit.ID(2000+n), `{"type":"task"}`).Code
		})
		both.Wait()
		if codes[0]+codes[1] != http.StatusOK+http.StatusBadRequest {
			t.Fatalf("one of the two edits must be refused, got %v", codes)
		}
	}
}
