package tasks_test

import (
	"testing"

	"github.com/Priyadharshan0903/Foglio/server/internal/testkit"
)

func TestDueDay(t *testing.T) {
	s := testkit.NewTeam(t)
	tasks := s.Path + "/tasks"
	one := tasks + "/" + testkit.ID(1)
	testkit.Expect(t, s.Send(t, "a", "POST", tasks, testkit.NewTask(1, `,"dueOn":"2026-03-01"`), 200),
		testkit.Object{"dueOn": "2026-03-01", "dueAt": "2026-03-01T11:00:00Z"})
	testkit.Expect(t, s.Send(t, "a", "POST", tasks, testkit.NewTask(2, `,"dueAt":"2026-03-01T00:00:00+05:30"`), 200),
		testkit.Object{"dueOn": "2026-03-01", "dueAt": "2026-02-28T18:30:00Z"})
	testkit.Expect(t, s.Send(t, "a", "POST", tasks, testkit.NewTask(3, ""), 200), testkit.Object{"dueOn": nil, "dueAt": nil})

	for _, c := range []struct{ body, day, at string }{
		{`{"dueOn":"2026-12-31"}`, "2026-12-31", "2026-12-31T11:00:00Z"},
		{`{"title":"Later"}`, "2026-12-31", "2026-12-31T11:00:00Z"},
		{`{"dueAt":"2026-12-31T00:00:00-08:00"}`, "2026-12-31", "2026-12-31T08:00:00Z"}, // Los Angeles
		{`{"dueAt":"2027-01-02T00:00:00+05:30"}`, "2027-01-02", "2027-01-01T18:30:00Z"}, // Chennai
		{`{"dueAt":"2027-01-02T00:00:00+11:00"}`, "2027-01-02", "2027-01-01T13:00:00Z"}, // Sydney
		{`{"dueOn":"2027-01-02","dueAt":"2027-01-05T00:00:00Z"}`, "2027-01-05", "2027-01-05T00:00:00Z"},
		{`{"dueOn":"2027-01-06","dueAt":"2027-01-09T00:00:00Z"}`, "2027-01-06", "2027-01-06T11:00:00Z"},
		{`{"dueOn":"9999-12-31"}`, "9999-12-31", "9999-12-31T11:00:00Z"},
		{`{"dueAt":"9999-12-31T23:00:00Z"}`, "9999-12-31", "9999-12-31T23:00:00Z"},
		{`{"dueOn":"0000-01-01"}`, "0000-01-01", "0000-01-01T11:00:00Z"},
	} {
		testkit.Expect(t, s.Send(t, "b", "PATCH", one, c.body, 200), testkit.Object{"dueOn": c.day, "dueAt": c.at})
	}
	for _, day := range []string{`"infinity"`, `"-infinity"`, `"2026-02-30"`, `"2026-1-2"`, `"10000-01-01"`, `"2026-01-01T00:00:00Z"`, `""`, `7`} {
		s.Send(t, "b", "PATCH", one, `{"dueOn":`+day+`}`, 400)
	}
	testkit.Expect(t, s.Send(t, "b", "PATCH", one, `{"dueAt":null}`, 200), testkit.Object{"dueOn": nil, "dueAt": nil})
	s.Send(t, "b", "PATCH", one, `{"dueOn":"2026-12-31"}`, 200)
	testkit.Expect(t, s.Send(t, "b", "PATCH", one, `{"dueOn":null}`, 200), testkit.Object{"dueOn": nil, "dueAt": nil})
}

func TestCreatorAndStart(t *testing.T) {
	s := testkit.NewTeam(t)
	tasks := s.Path + "/tasks"
	one := tasks + "/" + testkit.ID(1)
	testkit.Expect(t, s.Send(t, "b", "POST", tasks, testkit.NewTask(1, ""), 200), testkit.Object{"createdBy": s.UserB, "startedAt": nil, "canceledAt": nil})
	started := s.Send(t, "a", "PATCH", one, `{"statusId":"in_progress"}`, 200)
	if started["startedAt"] == nil || started["createdBy"] != s.UserB {
		t.Fatalf("want a start time and the same creator: %v", started)
	}
	for _, status := range []string{"todo", "in_progress", "done"} {
		testkit.Expect(t, s.Send(t, "a", "PATCH", one, `{"statusId":"`+status+`"}`, 200), testkit.Object{"startedAt": started["startedAt"]})
	}
	if s.Send(t, "a", "POST", tasks, `{"id":"`+testkit.ID(2)+`","title":"Now","statusId":"in_progress","rank":"n"}`, 200)["startedAt"] == nil {
		t.Fatal("a task created in progress has started")
	}
	s.Send(t, "a", "PATCH", one, `{"statusId":"missing"}`, 400)
	s.Send(t, "a", "PATCH", one, `{"createdBy":"`+s.UserA+`"}`, 400)
}
