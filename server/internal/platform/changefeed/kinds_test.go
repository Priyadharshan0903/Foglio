package changefeed_test

import (
	"fmt"
	"slices"
	"testing"

	"github.com/Priyadharshan0903/Foglio/server/internal/testkit"
)

func TestChangeKinds(t *testing.T) {
	s := testkit.NewTeam(t)
	read := func(query string) (kinds []string, cursor float64, more bool) {
		t.Helper()
		page := s.Send(t, "b", "GET", s.Path+"/changes?"+query, "", 200)
		for _, change := range page["changes"].([]any) {
			kinds = append(kinds, change.(testkit.Object)["kind"].(string))
		}
		return kinds, page["cursor"].(float64), page["hasMore"].(bool)
	}
	s.Send(t, "a", "POST", s.Path+"/notes", testkit.NewNote(1, ""), 200)
	for id := 1; id <= 3; id++ {
		s.Send(t, "a", "POST", s.Path+"/tasks", testkit.NewTask(id, ""), 200)
	}

	if kinds, cursor, _ := read("kind=note"); !slices.Equal(kinds, []string{"note"}) || cursor != 4 {
		t.Fatalf("got %v and cursor %v, want the note and the newest change", kinds, cursor)
	}
	if kinds, _, _ := read("kind=note&kind=task"); len(kinds) != 4 {
		t.Fatalf("got %v, want both kinds", kinds)
	}
	if kinds, cursor, _ := read("after=4&kind=note"); len(kinds) != 0 || cursor != 4 {
		t.Fatalf("got %v and cursor %v, want nothing new", kinds, cursor)
	}
	s.Send(t, "a", "GET", s.Path+"/changes?kind=secret", "", 400)
	s.Send(t, "a", "GET", s.Path+"/changes?kind=", "", 400)
	s.Send(t, "c", "GET", s.Path+"/changes?kind=note", "", 403)

	// A full page ends at its own last item, or the next page would skip the rest.
	for id := 10; id < 115; id++ {
		s.Send(t, "a", "POST", s.Path+"/tasks", testkit.NewTask(id, ""), 200)
	}
	s.Send(t, "a", "POST", s.Path+"/notes", testkit.NewNote(2, ""), 200)
	kinds, cursor, more := read("kind=task")
	if len(kinds) != 100 || !more || cursor != 101 {
		t.Fatalf("got %d tasks, cursor %v, more %v", len(kinds), cursor, more)
	}
	if kinds, cursor, more = read(fmt.Sprintf("kind=task&after=%.0f", cursor)); len(kinds) != 8 || more || cursor != 110 {
		t.Fatalf("got %d tasks, cursor %v, more %v", len(kinds), cursor, more)
	}
}
