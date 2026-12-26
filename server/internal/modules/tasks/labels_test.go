package tasks_test

import (
	"fmt"
	"slices"
	"sync"
	"testing"

	"github.com/Priyadharshan0903/Foglio/server/internal/testkit"
)

// labels returns the team's labels as name and ID.
func labels(t *testing.T, s *testkit.Team) (names []string, ids map[string]string) {
	t.Helper()
	ids = map[string]string{}
	for _, label := range s.Send(t, "b", "GET", s.Path+"/labels", "", 200)["labels"].([]any) {
		label := label.(testkit.Object)
		names = append(names, label["name"].(string))
		ids[label["name"].(string)] = label["id"].(string)
	}
	return names, ids
}

// changesAfter returns the kind of every change since the cursor, by item.
func changesAfter(t *testing.T, s *testkit.Team, after float64) (kinds map[string]string, cursor float64) {
	t.Helper()
	page := s.Send(t, "b", "GET", fmt.Sprintf("%s/changes?after=%.0f", s.Path, after), "", 200)
	kinds = map[string]string{}
	for _, change := range page["changes"].([]any) {
		change := change.(testkit.Object)
		kinds[change["id"].(string)] = change["kind"].(string)
	}
	return kinds, page["cursor"].(float64)
}

func TestLabels(t *testing.T) {
	s := testkit.NewTeam(t)
	tasks, path := s.Path+"/tasks", s.Path+"/labels"
	one := tasks + "/" + testkit.ID(1)

	// Apps that know only names create a label by using it.
	testkit.Expect(t, s.Send(t, "a", "POST", tasks, testkit.NewTask(1, `,"labels":["ui"," Bug ","UI"]`), 200), testkit.Object{"labels": []any{"ui", "Bug"}})
	testkit.Expect(t, s.Send(t, "b", "POST", tasks, testkit.NewTask(2, `,"labels":["bug"]`), 200), testkit.Object{"labels": []any{"Bug"}})
	testkit.Expect(t, s.Send(t, "b", "PATCH", one, `{"labels":["Bug","ui"]}`, 200), testkit.Object{"labels": []any{"Bug", "ui"}})
	names, ids := labels(t, s)
	if !slices.Equal(names, []string{"Bug", "ui"}) {
		t.Fatalf("a name in another case is the same label, got %v", names)
	}
	kinds, cursor := changesAfter(t, s, 0)
	if kinds[ids["Bug"]] != "label" || len(kinds) != 4 {
		t.Fatalf("a label made by a task must be sent as well: %v", kinds)
	}

	op := s.NewOp()
	for range 2 {
		testkit.Expect(t, s.SendOp(t, "b", "POST", path, op, `{"id":"`+testkit.ID(50)+`","name":" Docs ","color":"#AABBCC"}`, 200),
			testkit.Object{"id": testkit.ID(50), "name": "Docs", "color": "#aabbcc"})
	}
	s.Send(t, "a", "POST", path, `{"id":"`+testkit.ID(51)+`","name":"DOCS"}`, 409)
	s.Send(t, "a", "POST", path, `{"id":"`+testkit.ID(50)+`","name":"Other"}`, 409)
	for _, body := range []string{`{}`, `{"id":"` + testkit.ID(51) + `"}`, `{"name":"New"}`, `{"id":"` + testkit.ID(51) + `","name":" "}`, `{"id":"` + testkit.ID(51) + `","name":"New","color":"blue"}`} {
		s.Send(t, "a", "POST", path, body, 400)
	}

	// Only a new name changes the tasks.
	bug := path + "/" + ids["Bug"]
	_, cursor = changesAfter(t, s, cursor)
	testkit.Expect(t, s.Send(t, "a", "PATCH", bug, `{"color":"#ff0000"}`, 200), testkit.Object{"name": "Bug", "color": "#ff0000"})
	if kinds, cursor = changesAfter(t, s, cursor); len(kinds) != 1 {
		t.Fatalf("a color belongs to the label: %v", kinds)
	}
	testkit.Expect(t, s.Send(t, "a", "PATCH", bug, `{"name":"Defect"}`, 200), testkit.Object{"name": "Defect", "color": "#ff0000"})
	if kinds, cursor = changesAfter(t, s, cursor); len(kinds) != 3 || kinds[testkit.ID(1)] != "task" || kinds[testkit.ID(2)] != "task" {
		t.Fatalf("a new name must reach every task: %v", kinds)
	}
	testkit.Expect(t, s.Send(t, "b", "PATCH", one, `{}`, 200), testkit.Object{"labels": []any{"Defect", "ui"}})
	s.Send(t, "a", "PATCH", bug, `{"name":"UI"}`, 409)
	s.Send(t, "a", "PATCH", bug, `{"name":null}`, 400)
	s.Send(t, "a", "PATCH", path+"/"+testkit.ID(404), `{"name":"New"}`, 404)
	s.Send(t, "a", "PATCH", path+"/x", `{"name":"New"}`, 400)

	op = s.NewOp()
	for range 2 {
		s.SendOp(t, "b", "DELETE", bug, op, "", 204)
	}
	if kinds, _ = changesAfter(t, s, cursor); len(kinds) != 3 {
		t.Fatalf("a deleted label must reach every task: %v", kinds)
	}
	testkit.Expect(t, s.Send(t, "b", "PATCH", one, `{}`, 200), testkit.Object{"labels": []any{"ui"}})
	s.Send(t, "b", "DELETE", bug, "", 404)
	if len(history(t, s, "a", 2)) != 1 {
		t.Fatal("deleting a label is not an edit of the task")
	}

	for _, c := range []struct{ method, path, body string }{
		{"GET", path, ""}, {"POST", path, `{"id":"` + testkit.ID(60) + `","name":"New"}`}, {"PATCH", path + "/" + ids["ui"], `{"name":"New"}`}, {"DELETE", path + "/" + ids["ui"], ""},
	} {
		s.Send(t, "c", c.method, c.path, c.body, 403)
		s.Send(t, "", c.method, c.path, c.body, 401)
	}
	s.Send(t, "c", "PATCH", s.OtherPath+"/labels/"+ids["ui"], `{"name":"New"}`, 404)
}

func TestSameLabelAtOnce(t *testing.T) {
	s := testkit.NewTeam(t)
	var all sync.WaitGroup
	for n := range 10 {
		all.Go(func() {
			name := []string{"New", "new", "NEW"}[n%3]
			if rec := s.Do([]string{"a", "b"}[n%2], "POST", s.Path+"/tasks", s.NewOp(), testkit.NewTask(10+n, `,"labels":["`+name+`"]`)); rec.Code != 200 {
				t.Errorf("got %d: %s", rec.Code, rec.Body)
			}
		})
	}
	all.Wait()
	if names, _ := labels(t, s); len(names) != 1 {
		t.Fatalf("want one label, got %v", names)
	}
}
