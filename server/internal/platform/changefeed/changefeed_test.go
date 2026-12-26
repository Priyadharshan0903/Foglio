package changefeed_test

import (
	"fmt"
	"sync"
	"testing"

	"github.com/Priyadharshan0903/Foglio/server/internal/testkit"
)

func TestChangeFeed(t *testing.T) {
	s := testkit.NewTeam(t)
	tasks := s.Path + "/tasks"
	testkit.Expect(t, s.Send(t, "a", "GET", s.Path+"/changes", "", 200), testkit.Object{"changes": []any{}, "cursor": 0.0, "hasMore": false})
	for _, after := range []string{"-1", "x", "1.5"} {
		s.Send(t, "a", "GET", s.Path+"/changes?after="+after, "", 400)
	}
	s.Send(t, "a", "GET", s.Path+"/changes?after=1", "", 409)

	// Many writers at once, while a reader follows the feed. Nothing may be skipped.
	const writers, each = 6, 20
	var wg sync.WaitGroup
	failures := make(chan string, writers*each)
	for w := range writers {
		wg.Go(func() {
			for i := range each {
				if rec := s.Do([]string{"a", "b"}[w%2], "POST", tasks, s.NewOp(), testkit.NewTask(1000+w*each+i, "")); rec.Code != 200 {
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
		page := s.Send(t, "b", "GET", fmt.Sprintf("%s/changes?after=%.0f", s.Path, cursor), "", 200)
		for _, raw := range page["changes"].([]any) {
			item := raw.(testkit.Object)
			if item["seq"].(float64) <= cursor {
				t.Fatal("the feed went backwards")
			}
			seen[item["id"].(string)] = true
			tickets[item["task"].(testkit.Object)["ticketNumber"].(float64)] = true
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
	page := s.Send(t, "a", "GET", s.Path+"/changes", "", 200)
	if len(page["changes"].([]any)) != 100 || page["hasMore"] != true || page["cursor"] != 100.0 {
		t.Fatal("the first page must hold 100 changes and say there are more")
	}

	// A repeated operation adds nothing. An edited item appears once, with its latest state.
	target, op := tasks+"/"+testkit.ID(1000), s.NewOp()
	for range 2 {
		s.SendOp(t, "a", "PATCH", target, op, `{"title":"Edited"}`, 200)
	}
	s.Send(t, "a", "PATCH", target, `{"title":"Again"}`, 200)
	s.Send(t, "a", "DELETE", tasks+"/"+testkit.ID(1001), "", 204)
	page = s.Send(t, "b", "GET", fmt.Sprintf("%s/changes?after=%.0f", s.Path, cursor), "", 200)
	changes := page["changes"].([]any)
	if len(changes) != 2 || page["cursor"] != cursor+3 {
		t.Fatalf("want one edit and one deletion: %v", page)
	}
	testkit.Expect(t, changes[0].(testkit.Object)["task"].(testkit.Object), testkit.Object{"title": "Again", "version": 3.0})
	testkit.Expect(t, changes[1].(testkit.Object), testkit.Object{"id": testkit.ID(1001), "kind": "task"})
	if _, ok := changes[1].(testkit.Object)["task"]; ok {
		t.Fatal("a deleted task must be sent without content")
	}

	// The same request sent several times at once is saved once.
	op = s.NewOp()
	for range 5 {
		wg.Go(func() { s.Do("a", "POST", tasks, op, testkit.NewTask(5000, "")) })
	}
	wg.Wait()
	var rows int
	if err := s.Pool.QueryRow(s.Ctx, "SELECT count(*) FROM changes WHERE entity_id = $1", testkit.ID(5000)).Scan(&rows); err != nil || rows != 1 {
		t.Fatalf("a repeated create was saved %d times: %v", rows, err)
	}
}
