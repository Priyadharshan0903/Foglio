package projects_test

import (
	"fmt"
	"slices"
	"sync"
	"testing"

	"github.com/Priyadharshan0903/Foglio/server/internal/testkit"
)

// secondTeam adds a team to the same organization. Only person A is on it.
func secondTeam(t *testing.T, s *testkit.Team) (id string) {
	t.Helper()
	if err := s.Pool.QueryRow(s.Ctx, `WITH added AS (INSERT INTO teams (org_id, name, ticket_key) VALUES ($1, 'Design', 'DES') RETURNING org_id, id)
		INSERT INTO team_members (org_id, team_id, user_id) SELECT org_id, id, $2 FROM added RETURNING team_id::text`, s.Org, s.UserA).Scan(&id); err != nil {
		t.Fatal(err)
	}
	return id
}

func list(t *testing.T, s *testkit.Team, device, path string) (names []string, ids map[string]string) {
	t.Helper()
	ids = map[string]string{}
	for _, project := range s.Send(t, device, "GET", path+"/projects", "", 200)["projects"].([]any) {
		project := project.(testkit.Object)
		names = append(names, project["name"].(string))
		ids[project["name"].(string)] = project["id"].(string)
	}
	return names, ids
}

// changesAfter returns every item changed since the cursor. The value says whether its
// content was sent, which is false for one that was deleted.
func changesAfter(t *testing.T, s *testkit.Team, path string, after float64) (items map[string]bool, cursor float64) {
	t.Helper()
	page := s.Send(t, "a", "GET", fmt.Sprintf("%s/changes?after=%.0f", path, after), "", 200)
	items = map[string]bool{}
	for _, change := range page["changes"].([]any) {
		change := change.(testkit.Object)
		items[change["id"].(string)] = change[change["kind"].(string)] != nil
	}
	return items, page["cursor"].(float64)
}

func TestProjects(t *testing.T) {
	s := testkit.NewTeam(t)
	path, one := s.Path+"/projects", s.Path+"/projects/"+testkit.ID(50)
	const create = `{"id":"00000000-0000-4000-8000-000000000050","name":" Launch "%s}`

	op := s.NewOp()
	for range 2 {
		testkit.Expect(t, s.SendOp(t, "b", "POST", path, op, fmt.Sprintf(create, ""), 200), testkit.Object{"id": testkit.ID(50), "name": "Launch",
			"description": "", "status": "backlog", "leadId": nil, "startOn": nil, "targetOn": nil, "teamIds": []any{s.Path[len("/v1/teams/"):]}})
	}
	s.Send(t, "a", "POST", path, fmt.Sprintf(create, ""), 409)
	s.Send(t, "a", "POST", path, `{"id":"`+testkit.ID(51)+`","name":"LAUNCH"}`, 409)
	for _, extra := range []string{`,"status":"done"`, `,"status":null`, `,"description":null`, `,"startOn":"2026-02-30"`, `,"startOn":"2026-02-02","targetOn":"2026-02-01"`,
		`,"leadId":"` + s.Outsider + `"`, `,"leadId":"` + testkit.ID(404) + `"`, `,"teamIds":[]`} {
		s.Send(t, "a", "POST", path, fmt.Sprintf(`{"id":%q,"name":"New"%s}`, testkit.ID(52), extra), 400)
	}
	for _, body := range []string{`{}`, `{"name":"New"}`, `{"id":"` + testkit.ID(52) + `","name":" "}`, `{"id":"` + testkit.ID(52) + `","name":"A\nB"}`} {
		s.Send(t, "a", "POST", path, body, 400)
	}

	testkit.Expect(t, s.Send(t, "b", "PATCH", one, `{"status":"started","leadId":"`+s.UserB+`","startOn":"2026-02-01","targetOn":"2026-03-01","description":"Why"}`, 200),
		testkit.Object{"name": "Launch", "status": "started", "leadId": s.UserB, "startOn": "2026-02-01", "targetOn": "2026-03-01", "description": "Why"})
	s.Send(t, "a", "PATCH", one, `{"targetOn":"2026-01-01"}`, 400)
	s.Send(t, "a", "PATCH", one, `{"name":null}`, 400)
	testkit.Expect(t, s.Send(t, "a", "PATCH", one, `{"startOn":null}`, 200), testkit.Object{"startOn": nil, "targetOn": "2026-03-01"})
	s.Send(t, "a", "PATCH", path+"/"+testkit.ID(404), `{"name":"New"}`, 404)
	s.Send(t, "a", "PATCH", path+"/x", `{"name":"New"}`, 400)

	// A lead who leaves the organization stays, and does not block other edits.
	s.Send(t, "a", "DELETE", "/v1/orgs/"+s.Org+"/members/"+s.UserB, "", 204)
	testkit.Expect(t, s.Send(t, "a", "PATCH", one, `{"status":"paused"}`, 200), testkit.Object{"status": "paused", "leadId": s.UserB})
	s.Send(t, "a", "PATCH", one, `{"leadId":null}`, 200)
	s.Send(t, "a", "PATCH", one, `{"leadId":"`+s.UserB+`"}`, 400)

	op = s.NewOp()
	for range 2 {
		s.SendOp(t, "a", "DELETE", one, op, "", 204)
	}
	s.Send(t, "a", "DELETE", one, "", 404)
	s.Send(t, "a", "POST", path, fmt.Sprintf(create, ""), 409)
}

func TestProjectNamesOnTasks(t *testing.T) {
	s := testkit.NewTeam(t)
	tasks := s.Path + "/tasks"
	task := func(id int, body string) testkit.Object {
		t.Helper()
		return s.Send(t, "b", "PATCH", tasks+"/"+testkit.ID(id), body, 200)
	}
	first := s.Send(t, "b", "POST", tasks, testkit.NewTask(1, `,"project":" Launch "`), 200)
	names, ids := list(t, s, "a", s.Path)
	if !slices.Equal(names, []string{"Launch"}) || first["projectId"] != ids["Launch"] || first["project"] != "Launch" {
		t.Fatalf("a new name must create a project: %v %v", names, first)
	}
	testkit.Expect(t, s.Send(t, "b", "POST", tasks, testkit.NewTask(2, `,"project":"LAUNCH"`), 200), testkit.Object{"project": "Launch", "projectId": ids["Launch"]})
	testkit.Expect(t, s.Send(t, "b", "POST", tasks, testkit.NewTask(3, `,"project":" "`), 200), testkit.Object{"project": nil, "projectId": nil})
	s.Send(t, "b", "PATCH", tasks+"/"+testkit.ID(1), `{"projectId":null}`, 400)

	one := s.Path + "/projects/" + ids["Launch"]
	_, cursor := changesAfter(t, s, s.Path, 0)
	s.Send(t, "b", "PATCH", one, `{"status":"started"}`, 200)
	items, cursor := changesAfter(t, s, s.Path, cursor)
	if len(items) != 1 || !items[ids["Launch"]] {
		t.Fatalf("a status belongs to the project: %v", items)
	}
	s.Send(t, "b", "PATCH", one, `{"name":"Release"}`, 200)
	if items, cursor = changesAfter(t, s, s.Path, cursor); len(items) != 3 {
		t.Fatalf("a new name must reach every task: %v", items)
	}
	testkit.Expect(t, task(1, `{}`), testkit.Object{"project": "Release"})
	testkit.Expect(t, task(2, `{"project":null}`), testkit.Object{"project": nil, "projectId": nil})
	testkit.Expect(t, task(2, `{"project":"release"}`), testkit.Object{"project": "Release"})

	s.Send(t, "b", "DELETE", one, "", 403)
	_, cursor = changesAfter(t, s, s.Path, cursor)
	s.Send(t, "a", "DELETE", one, "", 204)
	items, _ = changesAfter(t, s, s.Path, cursor)
	if content, sent := items[ids["Launch"]]; !sent || content || !items[testkit.ID(1)] || !items[testkit.ID(2)] {
		t.Fatalf("want the project gone and its tasks sent: %v", items)
	}
	testkit.Expect(t, task(1, `{}`), testkit.Object{"project": nil, "projectId": nil})

	// Two people type the same new name at once.
	var all sync.WaitGroup
	for n := range 8 {
		all.Go(func() {
			if rec := s.Do([]string{"a", "b"}[n%2], "POST", tasks, s.NewOp(), testkit.NewTask(20+n, `,"project":"Both"`)); rec.Code != 200 {
				t.Errorf("got %d: %s", rec.Code, rec.Body)
			}
		})
	}
	all.Wait()
	if names, _ := list(t, s, "a", s.Path); !slices.Equal(names, []string{"Both"}) {
		t.Fatalf("want one project, got %v", names)
	}
}

func TestSharedProjects(t *testing.T) {
	s := testkit.NewTeam(t)
	design := secondTeam(t, s)
	platform, designPath := s.Path[len("/v1/teams/"):], "/v1/teams/"+design
	one := "/projects/" + testkit.ID(50)
	s.Send(t, "a", "POST", s.Path+"/projects", `{"id":"`+testkit.ID(50)+`","name":"Launch"}`, 200)
	s.Send(t, "a", "PATCH", designPath+one, `{"name":"New"}`, 404)

	add := s.Path + one + "/teams/"
	s.Send(t, "b", "PUT", add+design, "", 403)
	s.Send(t, "a", "PUT", add+s.OtherPath[len("/v1/teams/"):], "", 403)
	s.Send(t, "a", "PUT", add+"x", "", 400)
	s.Send(t, "a", "DELETE", add+platform, "", 409)
	s.Send(t, "a", "POST", designPath+"/projects", `{"id":"`+testkit.ID(51)+`","name":"launch"}`, 200)
	s.Send(t, "a", "PUT", add+design, "", 409)
	s.Send(t, "a", "DELETE", designPath+"/projects/"+testkit.ID(51), "", 204)

	op := s.NewOp()
	for range 2 {
		if teams := s.SendOp(t, "a", "PUT", add+design, op, "", 200)["teamIds"].([]any); len(teams) != 2 {
			t.Fatalf("want both teams, got %v", teams)
		}
	}
	s.Send(t, "a", "PUT", add+design, "", 200)

	// An edit from either team reaches both, with each team's own tasks.
	s.Send(t, "a", "POST", s.Path+"/tasks", testkit.NewTask(1, `,"project":"Launch"`), 200)
	s.Send(t, "a", "POST", designPath+"/tasks", testkit.NewTask(2, `,"project":"Launch"`), 200)
	_, here := changesAfter(t, s, s.Path, 0)
	_, there := changesAfter(t, s, designPath, 0)
	s.Send(t, "a", "PATCH", designPath+one, `{"name":"Release"}`, 200)
	items, here := changesAfter(t, s, s.Path, here)
	if len(items) != 2 || !items[testkit.ID(1)] || !items[testkit.ID(50)] {
		t.Fatalf("the first team missed the edit: %v", items)
	}
	if items, there = changesAfter(t, s, designPath, there); len(items) != 2 || !items[testkit.ID(2)] || !items[testkit.ID(50)] {
		t.Fatalf("the second team missed the edit: %v", items)
	}
	s.Send(t, "a", "POST", designPath+"/projects", `{"id":"`+testkit.ID(52)+`","name":"Other"}`, 200)
	s.Send(t, "b", "PATCH", s.Path+one, `{"name":"Other"}`, 409)
	_, there = changesAfter(t, s, designPath, there)

	// Edits of two projects from opposite teams must not wait for each other forever.
	s.Send(t, "a", "PUT", designPath+"/projects/"+testkit.ID(52)+"/teams/"+platform, "", 200)
	var all sync.WaitGroup
	for n := range 40 {
		all.Go(func() {
			path := []string{s.Path + one, designPath + "/projects/" + testkit.ID(52)}[n%2]
			if rec := s.Do("a", "PATCH", path, s.NewOp(), fmt.Sprintf(`{"description":"%d"}`, n)); rec.Code != 200 {
				t.Errorf("got %d: %s", rec.Code, rec.Body)
			}
		})
	}
	all.Wait()

	_, here = changesAfter(t, s, s.Path, here)
	_, there = changesAfter(t, s, designPath, there)
	s.Send(t, "b", "DELETE", add+design, "", 403)
	op = s.NewOp()
	for range 2 {
		s.SendOp(t, "a", "DELETE", add+design, op, "", 204)
	}
	if items, _ = changesAfter(t, s, s.Path, here); len(items) != 1 || !items[testkit.ID(50)] {
		t.Fatalf("the first team keeps the project: %v", items)
	}
	items, _ = changesAfter(t, s, designPath, there)
	if content, sent := items[testkit.ID(50)]; !sent || content || !items[testkit.ID(2)] {
		t.Fatalf("the second team must lose the project: %v", items)
	}
	testkit.Expect(t, s.Send(t, "a", "PATCH", designPath+"/tasks/"+testkit.ID(2), `{}`, 200), testkit.Object{"project": nil})
	testkit.Expect(t, s.Send(t, "a", "PATCH", s.Path+"/tasks/"+testkit.ID(1), `{}`, 200), testkit.Object{"project": "Release"})
	if names, _ := list(t, s, "a", designPath); !slices.Equal(names, []string{"Other"}) {
		t.Fatalf("got %v", names)
	}
}

func TestTeamFromAnotherOrganization(t *testing.T) {
	s := testkit.NewTeam(t)
	other := s.OtherPath[len("/v1/teams/"):]
	if _, err := s.Pool.Exec(s.Ctx, `WITH joined AS (INSERT INTO org_members (org_id, user_id, role) SELECT org_id, $2, 'admin' FROM teams WHERE id = $1 RETURNING org_id)
		INSERT INTO team_members (org_id, team_id, user_id) SELECT org_id, $1, $2 FROM joined`, other, s.UserA); err != nil {
		t.Fatal(err)
	}
	s.Send(t, "a", "POST", s.Path+"/projects", `{"id":"`+testkit.ID(50)+`","name":"Launch"}`, 200)
	s.Send(t, "a", "PUT", s.Path+"/projects/"+testkit.ID(50)+"/teams/"+other, "", 400)
	s.Send(t, "a", "POST", s.OtherPath+"/projects", `{"id":"`+testkit.ID(50)+`","name":"Launch"}`, 409)
}

func TestWhoCanUseProjects(t *testing.T) {
	s := testkit.NewTeam(t)
	path := s.Path + "/projects"
	s.Send(t, "a", "POST", path, `{"id":"`+testkit.ID(50)+`","name":"Launch"}`, 200)
	one := path + "/" + testkit.ID(50)
	team := one + "/teams/" + s.OtherPath[len("/v1/teams/"):]
	for _, c := range []struct{ method, path, body string }{
		{"GET", path, ""}, {"POST", path, `{"id":"` + testkit.ID(51) + `","name":"New"}`}, {"PATCH", one, `{"name":"New"}`}, {"DELETE", one, ""}, {"PUT", team, ""}, {"DELETE", team, ""},
	} {
		s.Send(t, "c", c.method, c.path, c.body, 403)
		s.Send(t, "", c.method, c.path, c.body, 401)
	}
	s.Send(t, "c", "PATCH", s.OtherPath+"/projects/"+testkit.ID(50), `{"name":"New"}`, 404)
	if names, _ := list(t, s, "c", s.OtherPath); len(names) != 0 {
		t.Fatalf("another organization sees %v", names)
	}
}
