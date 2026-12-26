package github_test

import (
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"

	"github.com/Priyadharshan0903/Foglio/server/internal/testkit"
)

type githubEvent struct {
	repository, number, second int
	title, body, branch, state string
	merged, draft              bool
	reviewer                   int
	review                     string
}

type githubSender struct {
	*testkit.Team
	lock       sync.Mutex
	deliveries int
}

func (g *githubSender) deliver(e githubEvent) int {
	at := fmt.Sprintf("2026-01-01T10:%02d:%02dZ", e.second/60, e.second%60)
	pr := object{"number": e.number, "title": e.title, "body": e.body, "state": "open", "draft": e.draft, "updated_at": at,
		"html_url": fmt.Sprintf("https://github.com/studio/repo%d/pull/%d", e.repository, e.number), "head": object{"ref": e.branch}}
	if e.state != "" {
		pr["state"] = e.state
	}
	if e.merged {
		pr["state"], pr["merged_at"] = "closed", at
	}
	event, name := object{"action": "edited", "pull_request": pr,
		"repository": object{"id": e.repository, "full_name": fmt.Sprintf("studio/repo%d", e.repository)}}, "pull_request"
	if e.review != "" {
		name, event["action"] = "pull_request_review", "submitted"
		id := e.reviewer*1000 + e.second
		if e.review == "dismissed" {
			event["action"], id = "dismissed", e.reviewer
		}
		event["review"] = object{"id": id, "state": e.review, "submitted_at": at, "user": object{"id": e.reviewer}}
	}
	body, _ := json.Marshal(event)
	return g.signed(name, string(body))
}

func (g *githubSender) signed(name, body string) int {
	g.lock.Lock()
	g.deliveries++
	delivery := testkit.ID(700000 + g.deliveries)
	g.lock.Unlock()
	mac := hmac.New(sha256.New, []byte(webhookSecret))
	mac.Write([]byte(body))
	req := httptest.NewRequest("POST", "/v1/webhooks/github", strings.NewReader(body))
	req.Header.Set("X-Hub-Signature-256", "sha256="+hex.EncodeToString(mac.Sum(nil)))
	req.Header.Set("X-GitHub-Event", name)
	req.Header.Set("X-GitHub-Delivery", delivery)
	req.Header.Set("Content-Type", "application/json")
	rec := httptest.NewRecorder()
	g.Mux.ServeHTTP(rec, req)
	return rec.Code
}

func TestPullRequestLinks(t *testing.T) {
	g := newGitHubTeam(t)
	g.connect(t, "a", g.settings)
	g.connect(t, "c", settingsPath(t, g.Team, g.OtherPath))
	tasks, repositories := g.Path+"/tasks", g.Path+"/repositories"
	hook := func(e githubEvent) {
		t.Helper()
		if code := g.deliver(e); code != 204 {
			t.Fatalf("delivery returned %d", code)
		}
	}
	for i := 1; i <= 3; i++ {
		g.Send(t, "a", "POST", tasks, testkit.NewTask(i, ""), 200)
	}
	g.Send(t, "c", "POST", g.OtherPath+"/tasks", testkit.NewTask(1, ""), 200)
	cursor := 0.0
	// changed returns the tasks sent since the last call.
	changed := func() map[string]object {
		t.Helper()
		page := g.Send(t, "b", "GET", fmt.Sprintf("%s/changes?after=%.0f", g.Path, cursor), "", 200)
		cursor = page["cursor"].(float64)
		found := map[string]object{}
		for _, raw := range page["changes"].([]any) {
			found[raw.(object)["id"].(string)] = raw.(object)["task"].(object)
		}
		return found
	}
	links := func(item object) string {
		var list []string
		for _, raw := range item["pullRequests"].([]any) {
			p := raw.(object)
			list = append(list, fmt.Sprintf("%s#%v:%v:%v:%v", p["repository"], p["number"], p["state"], p["review"], p["manual"]))
		}
		return strings.Join(list, " ")
	}
	only := func(id int, want string) {
		t.Helper()
		got := changed()
		if len(got) != 1 || got[testkit.ID(id)] == nil || links(got[testkit.ID(id)]) != want {
			t.Fatalf("want one change to task %d with %q, got %v", id, want, got)
		}
	}
	quiet := func() {
		t.Helper()
		if got := changed(); len(got) != 0 {
			t.Fatalf("unexpected changes: %v", got)
		}
	}
	changed()

	// Nothing is linked until a manager connects the repository.
	hook(githubEvent{repository: 7, number: 5, second: 1, title: "Search", branch: "feature/plat-1-search"})
	quiet()
	g.Send(t, "b", "PUT", repositories+"/7", "", 403)
	g.Send(t, "c", "PUT", repositories+"/7", "", 403)
	g.Send(t, "c", "GET", repositories, "", 403)
	for range 2 {
		list := g.Send(t, "a", "PUT", repositories+"/7", "", 200)
		testkit.Expect(t, list, object{"repositories": []any{object{"id": 7.0, "name": "studio/repo7"}}})
	}
	only(1, "studio/repo7#5:open:none:false")

	// The description links too. An edit removes only links whose last reference is gone.
	hook(githubEvent{repository: 7, number: 5, second: 2, title: "Search", body: "Resolves PLAT-2, not PLAT-20", branch: "feature/plat-1-search"})
	only(2, "studio/repo7#5:open:none:false")
	hook(githubEvent{repository: 7, number: 5, second: 2, title: "Search", body: "Resolves PLAT-2. Reworded.", branch: "feature/plat-1-search"})
	quiet()
	hook(githubEvent{repository: 7, number: 5, second: 3, title: "Search", branch: "feature/plat-1-search"})
	only(2, "")

	one := githubEvent{repository: 7, number: 5, title: "Search", branch: "feature/plat-1-search"}
	step := func(second int, edit func(*githubEvent), want string) {
		t.Helper()
		e := one
		e.second = second
		edit(&e)
		hook(e)
		only(1, "studio/repo7#5:"+want+":false")
	}
	step(4, func(e *githubEvent) { e.draft = true }, "draft:none")
	step(5, func(e *githubEvent) { e.reviewer, e.review = 1, "changes_requested" }, "open:changes_requested")
	hook(githubEvent{repository: 7, number: 5, second: 6, title: "Search", branch: "feature/plat-1-search", reviewer: 2, review: "approved"})
	quiet()
	changedReview := one
	changedReview.second, changedReview.reviewer, changedReview.review = 7, 1, "approved"
	hook(changedReview)
	only(1, "studio/repo7#5:open:approved:false")
	step(8, func(e *githubEvent) { e.state = "closed" }, "closed:approved")
	step(9, func(e *githubEvent) { e.merged = true }, "merged:approved")
	hook(one)
	quiet()
	var status string
	if err := g.Pool.QueryRow(g.Ctx, "SELECT status_id FROM tasks WHERE team_id = $1 AND id = $2", strings.TrimPrefix(g.Path, "/v1/teams/"), testkit.ID(1)).Scan(&status); err != nil || status != "todo" {
		t.Fatalf("a merge must not move the task, got %q: %v", status, err)
	}

	// Manual links survive edits. An unlinked pull request stays unlinked until someone relinks it.
	hook(githubEvent{repository: 7, number: 6, second: 1, title: "Untracked", branch: "tidy"})
	quiet()
	link := tasks + "/" + testkit.ID(3) + "/pull-requests"
	const url6 = `{"url":"https://github.com/studio/repo7/pull/6/files"}`
	for _, body := range []string{`{"url":"https://example.com/studio/repo7/pull/6"}`, `{"url":"https://github.com/studio/repo7/issues/6"}`, `{}`} {
		g.Send(t, "b", "POST", link, body, 400)
	}
	g.Send(t, "b", "POST", link, `{"url":"https://github.com/studio/repo7/pull/99"}`, 404)
	g.Send(t, "b", "POST", tasks+"/"+testkit.ID(99)+"/pull-requests", url6, 404)
	g.Send(t, "c", "POST", link, url6, 403)
	g.Send(t, "c", "POST", g.OtherPath+"/tasks/"+testkit.ID(1)+"/pull-requests", url6, 404)
	quiet()
	op := g.NewOp()
	for range 2 {
		g.SendOp(t, "b", "POST", link, op, url6, 200)
	}
	only(3, "studio/repo7#6:open:none:true")
	hook(githubEvent{repository: 7, number: 6, second: 2, title: "Renamed", branch: "tidy"})
	only(3, "studio/repo7#6:open:none:true")
	unlink := tasks + "/" + testkit.ID(1) + "/pull-requests/7/5"
	g.Send(t, "c", "DELETE", unlink, "", 403)
	g.Send(t, "b", "DELETE", tasks+"/"+testkit.ID(1)+"/pull-requests/x/5", "", 400)
	op = g.NewOp()
	for range 2 {
		g.SendOp(t, "b", "DELETE", unlink, op, "", 204)
	}
	only(1, "")
	g.Send(t, "b", "DELETE", unlink, "", 404)
	hook(githubEvent{repository: 7, number: 5, second: 20, title: "Search PLAT-1", branch: "feature/plat-1-search", merged: true})
	quiet()
	g.Send(t, "b", "POST", tasks+"/"+testkit.ID(1)+"/pull-requests", `{"url":"https://github.com/studio/repo7/pull/5"}`, 200)
	only(1, "studio/repo7#5:merged:approved:true")

	// The same PR number in another repository, and the same ticket ID in another organization, stay separate.
	hook(githubEvent{repository: 8, number: 5, second: 1, title: "PLAT-1 elsewhere"})
	g.Send(t, "c", "PUT", g.OtherPath+"/repositories/8", "", 200)
	quiet()
	g.Send(t, "a", "PUT", repositories+"/8", "", 200)
	only(1, "studio/repo7#5:merged:approved:true studio/repo8#5:open:none:false")
	other := g.Send(t, "c", "GET", g.OtherPath+"/changes", "", 200)["changes"].([]any)
	if got := links(other[0].(object)["task"].(object)); len(other) != 1 || got != "studio/repo8#5:open:none:false" {
		t.Fatalf("the other team sees %q", got)
	}

	g.Send(t, "b", "DELETE", repositories+"/7", "", 403)
	g.Send(t, "a", "DELETE", repositories+"/7", "", 204)
	got := changed()
	if len(got) != 2 || links(got[testkit.ID(1)]) != "studio/repo8#5:open:none:false" || links(got[testkit.ID(3)]) != "" {
		t.Fatalf("disconnecting must clear its pull requests: %v", got)
	}
	hook(githubEvent{repository: 7, number: 5, second: 30, title: "PLAT-1 again"})
	quiet()
	g.Send(t, "a", "DELETE", tasks+"/"+testkit.ID(1), "", 204)
}

// Deliveries, connections, manual links and edits at the same time must neither
// deadlock nor leave a task without its link.
func TestConcurrentPullRequests(t *testing.T) {
	g := newGitHubTeam(t)
	g.connect(t, "a", g.settings)
	g.connect(t, "c", settingsPath(t, g.Team, g.OtherPath))
	const count = 12
	for i := 1; i <= count; i++ {
		g.Send(t, "a", "POST", g.Path+"/tasks", testkit.NewTask(i, ""), 200)
	}
	g.Send(t, "c", "POST", g.OtherPath+"/tasks", testkit.NewTask(1, ""), 200)
	g.deliver(githubEvent{repository: 7, number: 100, second: 1, title: "First"})
	var wg sync.WaitGroup
	results := make(chan string, 100)
	check := func(what string, code, want int) {
		if code != want {
			results <- fmt.Sprintf("%s returned %d", what, code)
		}
	}
	for i := 1; i <= count; i++ {
		wg.Go(func() {
			check("delivery", g.deliver(githubEvent{repository: 7, number: i, second: 1, title: fmt.Sprintf("PLAT-%d", i)}), 204)
			check("edit", g.Do("b", "PATCH", g.Path+"/tasks/"+testkit.ID(i), g.NewOp(), `{"priority":1}`).Code, 200)
		})
	}
	wg.Go(func() { check("connect", g.Do("a", "PUT", g.Path+"/repositories/7", "", "").Code, 200) })
	wg.Go(func() { check("connect", g.Do("c", "PUT", g.OtherPath+"/repositories/7", "", "").Code, 200) })
	wg.Wait()
	close(results)
	for problem := range results {
		t.Error(problem)
	}
	var linked int
	if err := g.Pool.QueryRow(g.Ctx, "SELECT count(*) FROM task_pull_requests").Scan(&linked); err != nil || linked != count+1 {
		t.Fatalf("%d links, want %d: %v", linked, count+1, err)
	}
}

func TestPullRequestBeforeItsTask(t *testing.T) {
	g := newGitHubTeam(t)
	g.connect(t, "a", g.settings)
	g.Send(t, "a", "PUT", g.Path+"/repositories/7", "", 200)
	g.deliver(githubEvent{repository: 7, number: 1, second: 1, title: "PLAT-1 and PLAT-2"})
	g.deliver(githubEvent{repository: 7, number: 2, second: 2, title: "PLAT-12"})
	g.deliver(githubEvent{repository: 8, number: 3, second: 3, title: "PLAT-1 in a repository this team does not see"})
	numbers := func(item object) string {
		var out []string
		for _, raw := range item["pullRequests"].([]any) {
			out = append(out, fmt.Sprint(raw.(object)["number"]))
		}
		return strings.Join(out, " ")
	}
	for i := 1; i <= 2; i++ {
		if got := numbers(g.Send(t, "a", "POST", g.Path+"/tasks", testkit.NewTask(i, ""), 200)); got != "1" {
			t.Fatalf("new task %d has pull requests %q, want 1", i, got)
		}
	}
	for _, raw := range g.Send(t, "b", "GET", g.Path+"/changes", "", 200)["changes"].([]any) {
		if got := numbers(raw.(object)["task"].(object)); got != "1" {
			t.Fatalf("a teammate sees %q, want 1", got)
		}
	}
	// The pull request can stop naming a task it was linked to this way.
	g.deliver(githubEvent{repository: 7, number: 1, second: 4, title: "PLAT-2 only"})
	if got := numbers(g.Send(t, "a", "PATCH", g.Path+"/tasks/"+testkit.ID(1), `{"title":"Renamed"}`, 200)); got != "" {
		t.Fatalf("a stale link stayed: %q", got)
	}
}

func TestTaskAndPullRequestTogether(t *testing.T) {
	g := newGitHubTeam(t)
	g.connect(t, "a", g.settings)
	g.Send(t, "a", "PUT", g.Path+"/repositories/7", "", 200)
	var wg sync.WaitGroup
	for i := 1; i <= 12; i++ {
		wg.Go(func() { g.Send(t, "a", "POST", g.Path+"/tasks", testkit.NewTask(i, ""), 200) })
		wg.Go(func() { g.deliver(githubEvent{repository: 7, number: i, second: i, title: fmt.Sprintf("PLAT-%d", i)}) })
	}
	wg.Wait()
	var linked int
	if err := g.Pool.QueryRow(g.Ctx, `SELECT count(*) FROM task_pull_requests l JOIN tasks k ON k.id = l.task_id WHERE k.ticket_number = l.number`).Scan(&linked); err != nil || linked != 12 {
		t.Fatalf("%d of 12 linked, %v", linked, err)
	}
}

// Comparing every task with every pull request took longer than a request may.
func TestConnectBusyRepository(t *testing.T) {
	g := newGitHubTeam(t)
	g.connect(t, "a", g.settings)
	team := strings.TrimPrefix(g.Path, "/v1/teams/")
	for _, sql := range []string{
		`INSERT INTO tasks (team_id, id, ticket_number, title, status_id, rank, type, priority)
			SELECT $1, gen_random_uuid(), n, 'Task', 'todo', 'n', 'task', 0 FROM generate_series(1, 10000) n`,
		`INSERT INTO github_pull_requests (repository_id, number, repository, title, url, head_ref, state, draft, updated_at, ticket_refs)
			SELECT 7, n + 1, 'studio/repo7', 'Work', 'https://github.com', 'work', 'open', false, '2025-01-01',
				ARRAY['XPLAT-' || n, 'PLAT-' || CASE WHEN n <= 100 THEN n ELSE 999999999999999999 END]
			FROM generate_series(1, 10000) n JOIN teams t ON t.id = $1`,
	} {
		if _, err := g.Pool.Exec(g.Ctx, sql, team); err != nil {
			t.Fatal(err)
		}
	}
	g.Send(t, "a", "PUT", g.Path+"/repositories/7", "", 200)
	var linked, right int
	if err := g.Pool.QueryRow(g.Ctx, `SELECT count(*), count(*) FILTER (WHERE l.number = k.ticket_number + 1)
		FROM task_pull_requests l JOIN tasks k ON k.id = l.task_id`).Scan(&linked, &right); err != nil || linked != 100 || right != 100 {
		t.Fatalf("%d links, %d right, want 100: %v", linked, right, err)
	}
}
