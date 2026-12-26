package tasks_test

import (
	"strings"
	"testing"

	"github.com/Priyadharshan0903/Foglio/server/internal/testkit"
)

func TestTasks(t *testing.T) {
	s := testkit.NewTeam(t)
	tasks := s.Path + "/tasks"
	one, two, three := tasks+"/"+testkit.ID(1), tasks+"/"+testkit.ID(2), tasks+"/"+testkit.ID(3)

	columns := s.Send(t, "b", "GET", s.Path+"/statuses", "", 200)["statuses"].([]any)
	if len(columns) != 4 || columns[2].(testkit.Object)["category"] != "inProgress" {
		t.Fatalf("a new team needs the default columns: %v", columns)
	}

	createOp := s.NewOp()
	first := s.SendOp(t, "a", "POST", tasks, createOp, testkit.NewTask(1, ""), 200)
	testkit.Expect(t, first, testkit.Object{"id": testkit.ID(1), "ticketNumber": 1.0, "version": 1.0, "type": "task", "priority": 0.0, "description": "",
		"labels": []any{}, "blockedBy": []any{}, "assigneeId": nil, "completedAt": nil, "parentId": nil})
	s.SendOp(t, "a", "POST", tasks, createOp, testkit.NewTask(1, ""), 200)
	s.SendOp(t, "a", "POST", tasks, createOp, testkit.NewTask(2, ""), 409)
	s.Send(t, "a", "POST", tasks, testkit.NewTask(1, ""), 409)
	testkit.Expect(t, s.Send(t, "b", "POST", tasks, testkit.NewTask(2, `,"parentId":"`+testkit.ID(1)+`","blockedBy":["`+testkit.ID(1)+`"]`), 200),
		testkit.Object{"ticketNumber": 2.0, "parentId": testkit.ID(1), "blockedBy": []any{testkit.ID(1)}})

	for _, c := range []struct{ method, path, body string }{
		{"GET", s.Path + "/changes", ""}, {"GET", s.Path + "/statuses", ""}, {"POST", tasks, testkit.NewTask(9, "")},
		{"PATCH", one, `{"title":"Taken"}`}, {"DELETE", one, ""},
	} {
		s.Send(t, "c", c.method, c.path, c.body, 403)
		s.Send(t, "", c.method, c.path, c.body, 401)
	}
	s.Send(t, "c", "PATCH", s.OtherPath+"/tasks/"+testkit.ID(1), `{"title":"Taken"}`, 404)
	s.Send(t, "c", "POST", s.OtherPath+"/tasks", testkit.NewTask(9, `,"parentId":"`+testkit.ID(1)+`"`), 400)

	for _, body := range []string{
		`{}`, `{"id":null,"title":"x","statusId":"todo","rank":"n"}`, testkit.NewTask(9, `,"ticketNumber":7`), testkit.NewTask(9, `,"title":" "`),
		testkit.NewTask(9, `,"title":"a\u0000b"`), testkit.NewTask(9, `,"title":null`), testkit.NewTask(9, `,"labels":null`), testkit.NewTask(9, `,"rank":"a-b"`),
		testkit.NewTask(9, `,"rank":""`), testkit.NewTask(9, `,"type":"epic"`), testkit.NewTask(9, `,"priority":5`), testkit.NewTask(9, `,"estimate":-1`),
		testkit.NewTask(9, `,"statusId":"missing"`), testkit.NewTask(9, `,"parentId":"`+testkit.ID(9)+`"`), testkit.NewTask(9, `,"parentId":"`+testkit.ID(404)+`"`),
		testkit.NewTask(9, `,"blockedBy":["`+testkit.ID(9)+`"]`), testkit.NewTask(9, `,"blockedBy":["`+testkit.ID(404)+`"]`),
		testkit.NewTask(9, `,"blockedBy":["`+testkit.ID(1)+`","`+testkit.ID(1)+`"]`), testkit.NewTask(9, `,"assigneeId":"`+s.Outsider+`"`),
		testkit.NewTask(9, `,"description":"`+strings.Repeat("x", 262_145)+`"`),
	} {
		s.Send(t, "a", "POST", tasks, body, 400)
	}
	s.SendOp(t, "a", "POST", tasks, "", testkit.NewTask(9, ""), 400)
	testkit.Expect(t, s.Send(t, "a", "POST", tasks, testkit.NewTask(3, ""), 200), testkit.Object{"ticketNumber": 3.0})

	// Different fields from two people both stay. The later write to one field wins.
	s.Send(t, "a", "PATCH", one, `{"title":"Search","labels":["ui"],"dueAt":"2026-12-31T00:00:00Z"}`, 200)
	s.Send(t, "b", "PATCH", one, `{"priority":2,"assigneeId":"`+s.UserB+`"}`, 200)
	testkit.Expect(t, s.Send(t, "b", "PATCH", one, `{"title":"Find"}`, 200), testkit.Object{"title": "Find", "labels": []any{"ui"},
		"priority": 2.0, "assigneeId": s.UserB, "dueAt": "2026-12-31T00:00:00Z", "version": 4.0})
	testkit.Expect(t, s.Send(t, "a", "PATCH", one, `{"dueAt":null,"labels":[]}`, 200), testkit.Object{"dueAt": nil, "labels": []any{}, "title": "Find"})
	s.Send(t, "a", "PATCH", one, `{"title":null}`, 400)

	s.Send(t, "a", "PATCH", one, `{"description":"A"}`, 400)
	testkit.Expect(t, s.Send(t, "a", "PATCH", one, `{"description":"A","baseVersion":5}`, 200), testkit.Object{"version": 6.0})
	s.Send(t, "b", "PATCH", one, `{"description":"B","title":"Lost","baseVersion":5}`, 412)
	s.Send(t, "b", "PATCH", one, `{"description":"A","rank":"p","baseVersion":5}`, 200)
	testkit.Expect(t, s.Send(t, "b", "PATCH", one, `{"description":"B","baseVersion":6}`, 200), testkit.Object{"description": "B", "title": "Find", "rank": "p"})

	done := s.Send(t, "a", "PATCH", one, `{"statusId":"done"}`, 200)["completedAt"]
	if done == nil {
		t.Fatal("moving to Done must set the completion time")
	}
	testkit.Expect(t, s.Send(t, "a", "PATCH", one, `{"rank":"q"}`, 200), testkit.Object{"completedAt": done})
	testkit.Expect(t, s.Send(t, "a", "PATCH", one, `{"statusId":"todo"}`, 200), testkit.Object{"completedAt": nil})

	s.Send(t, "a", "PATCH", one, `{"parentId":"`+testkit.ID(2)+`"}`, 400)
	s.Send(t, "a", "PATCH", one, `{"blockedBy":["`+testkit.ID(2)+`"]}`, 400)
	s.Send(t, "a", "PATCH", three, `{"blockedBy":["`+testkit.ID(2)+`"]}`, 200)
	s.Send(t, "a", "PATCH", one, `{"blockedBy":["`+testkit.ID(3)+`"]}`, 400)
	s.Send(t, "a", "PATCH", one, `{"parentId":"`+testkit.ID(3)+`"}`, 200)

	// Leaving the team keeps the assignment, and the task stays editable.
	s.Send(t, "a", "DELETE", "/v1/orgs/"+s.Org+"/members/"+s.UserB, "", 204)
	s.Send(t, "b", "GET", s.Path+"/changes", "", 403)
	testkit.Expect(t, s.Send(t, "a", "PATCH", one, `{"title":"Kept"}`, 200), testkit.Object{"assigneeId": s.UserB})
	s.Send(t, "a", "PATCH", three, `{"assigneeId":"`+s.UserB+`"}`, 400)

	deleteOp := s.NewOp()
	s.SendOp(t, "a", "DELETE", one, deleteOp, "", 204)
	s.SendOp(t, "a", "DELETE", one, deleteOp, "", 204)
	s.Send(t, "a", "DELETE", one, "", 404)
	s.Send(t, "a", "PATCH", one, `{"title":"Back"}`, 404)
	s.SendOp(t, "a", "POST", tasks, createOp, testkit.NewTask(1, ""), 404)
	s.Send(t, "a", "POST", tasks, testkit.NewTask(1, ""), 409)
	testkit.Expect(t, s.Send(t, "a", "PATCH", two, `{"rank":"r"}`, 200), testkit.Object{"parentId": nil, "blockedBy": []any{}})
	testkit.Expect(t, s.Send(t, "a", "POST", tasks, testkit.NewTask(4, ""), 200), testkit.Object{"ticketNumber": 4.0})
}

// JSON turns a null inside a list of strings into an empty string, which then showed up as
// an empty tag.
func TestLabelNames(t *testing.T) {
	s := testkit.NewTeam(t)
	tasks := s.Path + "/tasks"
	one := tasks + "/" + testkit.ID(1)
	s.Send(t, "a", "POST", tasks, testkit.NewTask(1, `,"labels":["ui"]`), 200)
	for _, labels := range []string{`["ui",null]`, `[""]`, `["  "]`, `[1]`, `null`} {
		s.Send(t, "a", "POST", tasks, testkit.NewTask(9, `,"labels":`+labels), 400)
		s.Send(t, "b", "PATCH", one, `{"labels":`+labels+`}`, 400)
	}
	if _, err := s.Pool.Exec(s.Ctx, "UPDATE tasks SET labels = '{ui,\"\"}'"); err != nil {
		t.Fatal(err)
	}
	testkit.Expect(t, s.Send(t, "b", "PATCH", one, `{"title":"Still editable"}`, 200), testkit.Object{"labels": []any{"ui", ""}})
	testkit.Expect(t, s.Send(t, "b", "PATCH", one, `{"labels":["ui"]}`, 200), testkit.Object{"labels": []any{"ui"}})
}

// The time zone can move a date out of the years that JSON can hold. Such a task used to
// stop the whole team's sync.
func TestDueDateRange(t *testing.T) {
	s := testkit.NewTeam(t)
	tasks := s.Path + "/tasks"
	s.Send(t, "a", "POST", tasks, testkit.NewTask(1, ""), 200)
	for _, date := range []string{"9999-12-31T23:59:59-10:00", "0000-01-01T00:00:00+10:00"} {
		s.Send(t, "b", "POST", tasks, testkit.NewTask(9, `,"dueAt":"`+date+`"`), 400)
		s.Send(t, "b", "PATCH", tasks+"/"+testkit.ID(1), `{"dueAt":"`+date+`"}`, 400)
	}
	for sent, saved := range map[string]string{
		"9999-12-31T23:59:59.9999999Z": "9999-12-31T23:59:59.999999Z",
		"9999-12-31T23:59:59+10:00":    "9999-12-31T13:59:59Z",
		"0000-01-01T00:00:00Z":         "0000-01-01T00:00:00Z",
	} {
		testkit.Expect(t, s.Send(t, "b", "PATCH", tasks+"/"+testkit.ID(1), `{"dueAt":"`+sent+`"}`, 200), testkit.Object{"dueAt": saved})
		for _, device := range []string{"a", "b"} {
			if changes := s.Send(t, device, "GET", s.Path+"/changes", "", 200)["changes"].([]any); len(changes) != 1 {
				t.Errorf("%s got %d changes, want 1", device, len(changes))
			}
		}
	}
}
