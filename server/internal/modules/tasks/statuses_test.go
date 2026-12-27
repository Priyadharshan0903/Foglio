package tasks_test

import (
	"fmt"
	"slices"
	"strings"
	"testing"

	"github.com/Priyadharshan0903/Foglio/server/internal/testkit"
)

// order returns the status IDs from left to right.
func order(list testkit.Object) (ids []string) {
	for _, status := range list["statuses"].([]any) {
		ids = append(ids, status.(testkit.Object)["id"].(string))
	}
	return ids
}

func find(t *testing.T, list testkit.Object, id string) testkit.Object {
	t.Helper()
	for _, status := range list["statuses"].([]any) {
		if status := status.(testkit.Object); status["id"] == id {
			return status
		}
	}
	t.Fatalf("no status %s in %v", id, list)
	return nil
}

func TestEditStatuses(t *testing.T) {
	s := testkit.NewTeam(t)
	statuses := s.Path + "/statuses"
	const review = `{"id":"review","name":" In review ","category":"inProgress","color":"#AA00ff"}`

	op := s.NewOp()
	for range 2 {
		list := s.SendOp(t, "a", "POST", statuses, op, review, 200)
		if got := order(list); !slices.Equal(got, []string{"backlog", "todo", "in_progress", "review", "done"}) {
			t.Fatalf("a new status goes after the others of its kind, got %v", got)
		}
		testkit.Expect(t, find(t, list, "review"), testkit.Object{"name": "In review", "category": "inProgress", "color": "#aa00ff"})
	}
	if got := order(s.Send(t, "a", "POST", statuses, `{"id":"canceled","name":"Canceled","category":"canceled"}`, 200)); got[5] != "canceled" {
		t.Fatalf("the first status of a new kind goes last, got %v", got)
	}
	testkit.Expect(t, find(t, s.Send(t, "b", "GET", statuses, "", 200), "todo"), testkit.Object{"color": nil})

	// Every Mac gets the whole list, once for each team.
	page := s.Send(t, "b", "GET", s.Path+"/changes", "", 200)["changes"].([]any)
	if len(page) != 1 || len(order(page[0].(testkit.Object)["status"].(testkit.Object))) != 6 {
		t.Fatalf("want one change with the whole list: %v", page)
	}

	for _, body := range []string{
		`{}`, `{"id":"x","name":" ","category":"todo"}`, `{"id":"x","name":"A\nB","category":"todo"}`, `{"id":"x","name":"New","category":"later"}`,
		`{"id":"a/b","name":"New","category":"todo"}`, `{"id":"","name":"New","category":"todo"}`, `{"id":"x","name":"New","category":"todo","color":"red"}`,
		`{"id":"x","name":"` + strings.Repeat("x", 81) + `","category":"todo"}`, `{"id":"x","name":"New","category":"todo","position":1}`,
	} {
		s.Send(t, "a", "POST", statuses, body, 400)
	}
	s.Send(t, "a", "POST", statuses, `{"id":"review","name":"New","category":"todo"}`, 409)
	s.Send(t, "a", "POST", statuses, `{"id":"x","name":"DONE","category":"todo"}`, 409)

	one := statuses + "/review"
	testkit.Expect(t, find(t, s.Send(t, "a", "PATCH", one, `{"name":"Checking"}`, 200), "review"), testkit.Object{"name": "Checking", "color": "#aa00ff"})
	testkit.Expect(t, find(t, s.Send(t, "a", "PATCH", one, `{"color":null}`, 200), "review"), testkit.Object{"name": "Checking", "color": nil})
	for position, want := range [][]string{
		{"review", "backlog", "todo", "in_progress", "done", "canceled"}, {"backlog", "review", "todo", "in_progress", "done", "canceled"},
	} {
		if got := order(s.Send(t, "a", "PATCH", one, fmt.Sprintf(`{"position":%d}`, position), 200)); !slices.Equal(got, want) {
			t.Fatalf("position %d gave %v", position, got)
		}
	}
	if got := order(s.Send(t, "a", "PATCH", one, `{"position":5}`, 200)); got[5] != "review" {
		t.Fatalf("the last position gave %v", got)
	}
	for _, body := range []string{`{"position":6}`, `{"position":-1}`, `{"position":null}`, `{"name":null}`, `{"name":""}`, `{"category":"done"}`, `{"color":"#12"}`} {
		s.Send(t, "a", "PATCH", one, body, 400)
	}
	s.Send(t, "a", "PATCH", one, `{"name":"to DO"}`, 409)
	s.Send(t, "a", "PATCH", one, `{"name":"CHECKING"}`, 200)
	s.Send(t, "a", "PATCH", statuses+"/missing", `{"name":"New"}`, 404)
	s.Send(t, "a", "PATCH", statuses+"/todo", `{"name":"Next"}`, 200)

	for n := range 14 {
		s.Send(t, "a", "POST", statuses, fmt.Sprintf(`{"id":"extra%d","name":"Extra %d","category":"todo"}`, n, n), 200)
	}
	s.Send(t, "a", "POST", statuses, `{"id":"x","name":"New","category":"todo"}`, 409)
}

func TestWhoCanEditStatuses(t *testing.T) {
	s := testkit.NewTeam(t)
	statuses := s.Path + "/statuses"
	try := func(device string, add, edit, remove int) {
		t.Helper()
		s.Send(t, device, "POST", statuses, `{"id":"review","name":"Review","category":"todo"}`, add)
		s.Send(t, device, "PATCH", statuses+"/review", `{"name":"Check"}`, edit)
		s.Send(t, device, "DELETE", statuses+"/review", "", remove)
	}
	try("b", 403, 403, 403)
	try("c", 403, 403, 403)
	try("", 401, 401, 401)
	s.Send(t, "a", "PATCH", "/v1/orgs/"+s.Org+"/members/"+s.UserB, `{"role":"admin"}`, 204)
	try("b", 200, 200, 204)
}

func TestDeleteStatus(t *testing.T) {
	s := testkit.NewTeam(t)
	statuses, tasks := s.Path+"/statuses", s.Path+"/tasks"
	for _, id := range []string{"review", "empty"} {
		s.Send(t, "a", "POST", statuses, `{"id":"`+id+`","name":"`+id+`","category":"inProgress"}`, 200)
	}
	for id := 1; id <= 3; id++ {
		s.Send(t, "b", "POST", tasks, fmt.Sprintf(`{"id":%q,"title":"Task","statusId":"review","rank":"n"}`, testkit.ID(id)), 200)
	}
	s.Send(t, "b", "DELETE", tasks+"/"+testkit.ID(3), "", 204)

	s.Send(t, "a", "DELETE", statuses+"/empty", "", 204)
	s.Send(t, "a", "DELETE", statuses+"/empty", "", 404)
	s.Send(t, "a", "DELETE", statuses+"/todo?moveTo=done", "", 400)
	s.Send(t, "a", "DELETE", statuses+"/review", "", 409)
	s.Send(t, "a", "DELETE", statuses+"/review?moveTo=review", "", 400)
	s.Send(t, "a", "DELETE", statuses+"/review?moveTo=missing", "", 400)

	last := s.Send(t, "b", "GET", s.Path+"/changes", "", 200)["cursor"].(float64)
	op := s.NewOp()
	for range 2 {
		s.SendOp(t, "a", "DELETE", statuses+"/review?moveTo=done", op, "", 204)
	}
	kinds := map[string]int{}
	for _, change := range s.Send(t, "b", "GET", fmt.Sprintf("%s/changes?after=%.0f", s.Path, last), "", 200)["changes"].([]any) {
		change := change.(testkit.Object)
		kinds[change["kind"].(string)]++
		if task, ok := change["task"].(testkit.Object); ok && (task["statusId"] != "done" || task["completedAt"] == nil || task["version"] != 2.0) {
			t.Fatalf("a moved task must be done: %v", task)
		}
	}
	if kinds["task"] != 3 || kinds["status"] != 1 {
		t.Fatalf("every moved task and the list must be sent, got %v", kinds)
	}
	for id := 1; id <= 3; id++ {
		if got := latest(t, s, id, s.UserA)["status"]; got[0].(testkit.Object)["name"] != "review" {
			t.Fatalf("history must show the move: %v", got)
		}
	}
	testkit.Expect(t, s.Send(t, "b", "POST", tasks+"/"+testkit.ID(3)+"/restore", "", 200), testkit.Object{"statusId": "done"})
}

func TestCanceled(t *testing.T) {
	s := testkit.NewTeam(t)
	one := s.Path + "/tasks/" + testkit.ID(1)
	s.Send(t, "a", "POST", s.Path+"/statuses", `{"id":"canceled","name":"Canceled","category":"canceled"}`, 200)
	s.Send(t, "a", "POST", s.Path+"/tasks", testkit.NewTask(1, `,"statusId":"canceled"`), 200)
	canceled := s.Send(t, "b", "PATCH", one, `{"rank":"q"}`, 200)
	if canceled["canceledAt"] == nil || canceled["completedAt"] != nil || canceled["startedAt"] != nil {
		t.Fatalf("want only a cancel time: %v", canceled)
	}
	testkit.Expect(t, s.Send(t, "b", "PATCH", one, `{"statusId":"done"}`, 200), testkit.Object{"canceledAt": nil})
	testkit.Expect(t, s.Send(t, "b", "PATCH", one, `{"statusId":"todo"}`, 200), testkit.Object{"canceledAt": nil, "completedAt": nil})
}
