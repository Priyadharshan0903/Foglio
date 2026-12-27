package cycles_test

import (
	"fmt"
	"sync"
	"testing"

	"github.com/Priyadharshan0903/Foglio/server/internal/testkit"
)

func cycle(id int, starts, ends, extra string) string {
	return fmt.Sprintf(`{"id":%q,"startsOn":%q,"endsOn":%q%s}`, testkit.ID(id), starts, ends, extra)
}

func TestCycles(t *testing.T) {
	s := testkit.NewTeam(t)
	path := s.Path + "/cycles"
	first := path + "/" + testkit.ID(50)
	op := s.NewOp()
	for range 2 {
		testkit.Expect(t, s.SendOp(t, "b", "POST", path, op, cycle(50, "2026-03-02", "2026-03-15", `,"name":" Spring "`), 200),
			testkit.Object{"id": testkit.ID(50), "number": 1.0, "name": "Spring", "startsOn": "2026-03-02", "endsOn": "2026-03-15"})
	}
	// Back to back is fine, and so is a single day.
	testkit.Expect(t, s.Send(t, "a", "POST", path, cycle(51, "2026-03-16", "2026-03-16", `,"name":" "`), 200), testkit.Object{"number": 2.0, "name": nil})
	s.Send(t, "a", "POST", path, cycle(52, "2026-02-16", "2026-03-01", ""), 200)
	for _, dates := range [][2]string{{"2026-03-15", "2026-03-20"}, {"2026-03-05", "2026-03-06"}, {"2026-01-01", "2026-12-31"}, {"2026-03-16", "2026-03-16"}} {
		s.Send(t, "a", "POST", path, cycle(53, dates[0], dates[1], ""), 409)
	}
	s.Send(t, "a", "POST", path, cycle(50, "2027-01-01", "2027-01-02", ""), 409)
	for _, body := range []string{`{}`, cycle(53, "2027-01-02", "2027-01-01", ""), cycle(53, "2027-01-01", "2027-02-30", ""), cycle(53, "2027-01-01", "2027-01-02", `,"number":7`),
		cycle(53, "2027-01-01", "2027-01-02", `,"name":"A\nB"`), `{"id":"` + testkit.ID(53) + `","startsOn":"2027-01-01"}`} {
		s.Send(t, "a", "POST", path, body, 400)
	}
	starts := ""
	for _, cycle := range s.Send(t, "b", "GET", path, "", 200)["cycles"].([]any) {
		starts += cycle.(testkit.Object)["startsOn"].(string) + " "
	}
	if starts != "2026-02-16 2026-03-02 2026-03-16 " {
		t.Fatalf("want them by date, got %s", starts)
	}

	testkit.Expect(t, s.Send(t, "b", "PATCH", first, `{"startsOn":"2026-03-03"}`, 200), testkit.Object{"name": "Spring", "startsOn": "2026-03-03"})
	testkit.Expect(t, s.Send(t, "b", "PATCH", first, `{"name":null}`, 200), testkit.Object{"name": nil, "number": 1.0})
	s.Send(t, "b", "PATCH", first, `{"endsOn":"2026-03-16"}`, 409)
	s.Send(t, "b", "PATCH", first, `{"endsOn":"2026-03-01"}`, 400)
	s.Send(t, "b", "PATCH", first, `{"endsOn":null}`, 400)
	s.Send(t, "b", "PATCH", path+"/"+testkit.ID(404), `{"name":"New"}`, 404)
}

func TestTasksInCycles(t *testing.T) {
	s := testkit.NewTeam(t)
	path, tasks := s.Path+"/cycles", s.Path+"/tasks"
	one, first := tasks+"/"+testkit.ID(1), path+"/"+testkit.ID(50)
	s.Send(t, "a", "POST", path, cycle(50, "2026-03-02", "2026-03-15", `,"name":"Spring"`), 200)
	s.Send(t, "c", "POST", s.OtherPath+"/cycles", cycle(60, "2026-03-02", "2026-03-15", ""), 200)
	testkit.Expect(t, s.Send(t, "a", "POST", tasks, testkit.NewTask(1, `,"cycleId":"`+testkit.ID(50)+`"`), 200), testkit.Object{"cycleId": testkit.ID(50)})
	testkit.Expect(t, s.Send(t, "b", "PATCH", one, `{"title":"Old app"}`, 200), testkit.Object{"cycleId": testkit.ID(50)})
	s.Send(t, "a", "PATCH", one, `{"cycleId":"`+testkit.ID(60)+`"}`, 400)
	s.Send(t, "a", "PATCH", one, `{"cycleId":"`+testkit.ID(404)+`"}`, 400)
	s.Send(t, "b", "PATCH", one, `{"cycleId":null}`, 200)
	s.Send(t, "b", "PATCH", one, `{"cycleId":"`+testkit.ID(50)+`"}`, 200)

	history := s.Send(t, "a", "GET", one+"/history", "", 200)["history"].([]any)
	change := history[0].(testkit.Object)["changes"].([]any)[0].(testkit.Object)
	if change["field"] != "cycle" || change["old"] != nil {
		t.Fatalf("history must show the new cycle: %v", change)
	}
	testkit.Expect(t, change["new"].(testkit.Object), testkit.Object{"id": testkit.ID(50), "number": 1.0, "name": "Spring"})

	cursor := s.Send(t, "a", "GET", s.Path+"/changes", "", 200)["cursor"].(float64)
	s.Send(t, "b", "DELETE", first, "", 403)
	op := s.NewOp()
	for range 2 {
		s.SendOp(t, "a", "DELETE", first, op, "", 204)
	}
	s.Send(t, "a", "DELETE", first, "", 404)
	changes := s.Send(t, "b", "GET", fmt.Sprintf("%s/changes?after=%.0f", s.Path, cursor), "", 200)["changes"].([]any)
	if len(changes) != 2 || changes[1].(testkit.Object)["cycle"] != nil {
		t.Fatalf("want the task and the deleted cycle: %v", changes)
	}
	testkit.Expect(t, changes[0].(testkit.Object)["task"].(testkit.Object), testkit.Object{"cycleId": nil})
}

func TestCyclesAtOnce(t *testing.T) {
	s := testkit.NewTeam(t)
	var all sync.WaitGroup
	codes := make(chan int, 10)
	for n := range 10 {
		all.Go(func() {
			codes <- s.Do([]string{"a", "b"}[n%2], "POST", s.Path+"/cycles", s.NewOp(), cycle(50+n, "2026-03-02", "2026-03-15", "")).Code
		})
	}
	all.Wait()
	close(codes)
	count := map[int]int{}
	for code := range codes {
		count[code]++
	}
	if count[200] != 1 || count[409] != 9 {
		t.Fatalf("only one of the overlapping cycles can be saved: %v", count)
	}
}

func TestWhoCanUseCycles(t *testing.T) {
	s := testkit.NewTeam(t)
	path := s.Path + "/cycles"
	s.Send(t, "a", "POST", path, cycle(50, "2026-03-02", "2026-03-15", ""), 200)
	for _, c := range []struct{ method, path, body string }{
		{"GET", path, ""}, {"POST", path, cycle(51, "2027-03-02", "2027-03-15", "")}, {"PATCH", path + "/" + testkit.ID(50), `{"name":"New"}`}, {"DELETE", path + "/" + testkit.ID(50), ""},
	} {
		s.Send(t, "c", c.method, c.path, c.body, 403)
		s.Send(t, "", c.method, c.path, c.body, 401)
	}
	s.Send(t, "c", "PATCH", s.OtherPath+"/cycles/"+testkit.ID(50), `{"name":"New"}`, 404)
}
