package tasks_test

import (
	"fmt"
	"testing"

	"github.com/Priyadharshan0903/Foglio/server/internal/testkit"
)

func TestRelations(t *testing.T) {
	s := testkit.NewTeam(t)
	tasks := s.Path + "/tasks"
	list := func(ids ...int) string {
		body := ""
		for i, id := range ids {
			if i > 0 {
				body += ","
			}
			body += `"` + testkit.ID(id) + `"`
		}
		return "[" + body + "]"
	}
	ids := func(ids ...int) []any {
		found := []any{}
		for _, id := range ids {
			found = append(found, testkit.ID(id))
		}
		return found
	}
	patch := func(id int, body string, status int) testkit.Object {
		t.Helper()
		return s.Send(t, "b", "PATCH", tasks+"/"+testkit.ID(id), body, status)
	}
	current := func(id int) testkit.Object {
		t.Helper()
		return patch(id, `{}`, 200)
	}
	sent := func(after float64) map[string]bool {
		t.Helper()
		found := map[string]bool{}
		for _, change := range s.Send(t, "a", "GET", fmt.Sprintf("%s/changes?after=%.0f", s.Path, after), "", 200)["changes"].([]any) {
			found[change.(testkit.Object)["id"].(string)] = true
		}
		return found
	}
	cursor := func() float64 {
		t.Helper()
		return s.Send(t, "a", "GET", s.Path+"/changes", "", 200)["cursor"].(float64)
	}
	for id := 1; id <= 4; id++ {
		s.Send(t, "a", "POST", tasks, testkit.NewTask(id, ""), 200)
	}
	testkit.Expect(t, s.Send(t, "a", "POST", tasks, testkit.NewTask(5, `,"relatesTo":`+list(1)+`,"duplicates":`+list(2)), 200),
		testkit.Object{"relatesTo": ids(1), "duplicates": ids(2), "blockedBy": ids()})

	before := cursor()
	testkit.Expect(t, patch(1, `{"relatesTo":`+list(2, 3)+`}`, 200), testkit.Object{"relatesTo": ids(2, 3)})
	if got := sent(before); len(got) != 3 {
		t.Fatalf("both sides of a new link must be sent, got %v", got)
	}
	before = cursor()
	patch(1, `{"relatesTo":`+list(2)+`}`, 200)
	if got := sent(before); len(got) != 2 || !got[testkit.ID(3)] {
		t.Fatalf("both sides of a removed link must be sent, got %v", got)
	}
	if got := latest(t, s, 1, s.UserB)["relatesTo"]; len(got[0].([]any)) != 2 || len(got[1].([]any)) != 1 {
		t.Fatalf("history must show the link that went: %v", got)
	}

	// An app from before the other kinds sends only blockers.
	testkit.Expect(t, patch(1, `{"title":"Old app","blockedBy":`+list(4)+`}`, 200), testkit.Object{"relatesTo": ids(2), "blockedBy": ids(4)})
	testkit.Expect(t, patch(1, `{"blockedBy":[]}`, 200), testkit.Object{"relatesTo": ids(2), "blockedBy": ids()})

	// A pair has one relation, so a new one replaces it from either side.
	testkit.Expect(t, patch(1, `{"duplicates":`+list(2)+`}`, 200), testkit.Object{"relatesTo": ids(), "duplicates": ids(2)})
	testkit.Expect(t, patch(2, `{"relatesTo":`+list(1)+`}`, 200), testkit.Object{"relatesTo": ids(1)})
	testkit.Expect(t, current(1), testkit.Object{"duplicates": ids(), "relatesTo": ids()})
	patch(1, `{"blockedBy":`+list(2)+`}`, 200)
	testkit.Expect(t, patch(2, `{"blockedBy":`+list(1)+`}`, 200), testkit.Object{"blockedBy": ids(1), "relatesTo": ids()})
	testkit.Expect(t, current(1), testkit.Object{"blockedBy": ids()})

	// Only blockers can go round in a circle.
	patch(3, `{"blockedBy":`+list(2)+`}`, 200)
	patch(1, `{"blockedBy":`+list(3)+`}`, 400)
	testkit.Expect(t, current(1), testkit.Object{"blockedBy": ids()})
	patch(4, `{"relatesTo":`+list(3)+`}`, 200)
	patch(3, `{"relatesTo":`+list(1)+`}`, 200)
	patch(1, `{"relatesTo":`+list(4)+`}`, 200)

	for _, kind := range []string{"relatesTo", "duplicates"} {
		for _, body := range []string{list(4), list(404), list(1, 1), `null`, `[null]`} {
			patch(4, `{"`+kind+`":`+body+`}`, 400)
		}
	}
	patch(2, `{"relatesTo":`+list(4)+`,"duplicates":`+list(4)+`}`, 400)
	s.Send(t, "c", "POST", s.OtherPath+"/tasks", testkit.NewTask(9, `,"relatesTo":`+list(1)), 400)

	patch(4, `{"duplicates":`+list(5)+`}`, 200)
	s.Send(t, "a", "DELETE", tasks+"/"+testkit.ID(5), "", 204)
	testkit.Expect(t, current(4), testkit.Object{"duplicates": ids()})
	s.Send(t, "a", "POST", tasks+"/"+testkit.ID(5)+"/restore", "", 200)
	testkit.Expect(t, current(4), testkit.Object{"duplicates": ids(5)})
	s.Send(t, "a", "DELETE", tasks+"/"+testkit.ID(5), "", 204)
	s.Send(t, "a", "DELETE", tasks+"/"+testkit.ID(5)+"?permanent=true", "", 204)
	testkit.Expect(t, current(4), testkit.Object{"duplicates": ids()})
}
