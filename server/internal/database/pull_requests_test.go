package database_test

import (
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"

	"github.com/Priyadharshan0903/Foglio/server/internal/httpapi"
)

type githubEvent struct {
	repository, number, second int
	title, body, branch, state string
	merged, draft              bool
	reviewer                   int
	review                     string
}

type githubSender struct {
	*syncTeam
	lock       sync.Mutex
	deliveries int
}

func newGitHubSender(t *testing.T) *githubSender {
	s := newSyncTeam(t)
	httpapi.RegisterGitHubWebhook(s.mux.(*http.ServeMux), s.pool, webhookSecret, slog.Default())
	return &githubSender{syncTeam: s}
}

func (g *githubSender) deliver(e githubEvent) int {
	g.lock.Lock()
	g.deliveries++
	delivery := testID(700000 + g.deliveries)
	g.lock.Unlock()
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
	mac := hmac.New(sha256.New, []byte(webhookSecret))
	mac.Write(body)
	req := httptest.NewRequest("POST", "/v1/webhooks/github", strings.NewReader(string(body)))
	req.Header.Set("X-Hub-Signature-256", "sha256="+hex.EncodeToString(mac.Sum(nil)))
	req.Header.Set("X-GitHub-Event", name)
	req.Header.Set("X-GitHub-Delivery", delivery)
	req.Header.Set("Content-Type", "application/json")
	rec := httptest.NewRecorder()
	g.mux.ServeHTTP(rec, req)
	return rec.Code
}

func TestPullRequestLinks(t *testing.T) {
	g := newGitHubSender(t)
	tasks, repositories := g.path+"/tasks", g.path+"/repositories"
	hook := func(e githubEvent) {
		t.Helper()
		if code := g.deliver(e); code != 204 {
			t.Fatalf("delivery returned %d", code)
		}
	}
	for i := 1; i <= 3; i++ {
		g.send(t, "a", "POST", tasks, newTask(i, ""), 200)
	}
	g.send(t, "c", "POST", g.otherPath+"/tasks", newTask(1, ""), 200)
	cursor := 0.0
	// changed returns the tasks sent since the last call.
	changed := func() map[string]object {
		t.Helper()
		page := g.send(t, "b", "GET", fmt.Sprintf("%s/changes?after=%.0f", g.path, cursor), "", 200)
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
		if len(got) != 1 || got[testID(id)] == nil || links(got[testID(id)]) != want {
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
	g.send(t, "a", "POST", repositories, `{"repository":"studio/unknown"}`, 404)
	g.send(t, "a", "POST", repositories, `{"repository":"not a name"}`, 400)
	g.send(t, "b", "POST", repositories, `{"repository":"studio/repo7"}`, 403)
	g.send(t, "c", "POST", repositories, `{"repository":"studio/repo7"}`, 403)
	g.send(t, "c", "GET", repositories, "", 403)
	for range 2 {
		list := g.send(t, "a", "POST", repositories, `{"repository":"Studio/Repo7"}`, 200)
		expect(t, list, object{"repositories": []any{object{"id": 7.0, "name": "studio/repo7"}}})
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
	if err := g.pool.QueryRow(g.ctx, "SELECT status_id FROM tasks WHERE team_id = $1 AND id = $2", strings.TrimPrefix(g.path, "/v1/teams/"), testID(1)).Scan(&status); err != nil || status != "todo" {
		t.Fatalf("a merge must not move the task, got %q: %v", status, err)
	}

	// Manual links survive edits. An unlinked pull request stays unlinked until someone relinks it.
	hook(githubEvent{repository: 7, number: 6, second: 1, title: "Untracked", branch: "tidy"})
	quiet()
	link := tasks + "/" + testID(3) + "/pull-requests"
	const url6 = `{"url":"https://github.com/studio/repo7/pull/6/files"}`
	for _, body := range []string{`{"url":"https://example.com/studio/repo7/pull/6"}`, `{"url":"https://github.com/studio/repo7/issues/6"}`, `{}`} {
		g.send(t, "b", "POST", link, body, 400)
	}
	g.send(t, "b", "POST", link, `{"url":"https://github.com/studio/repo7/pull/99"}`, 404)
	g.send(t, "b", "POST", tasks+"/"+testID(99)+"/pull-requests", url6, 404)
	g.send(t, "c", "POST", link, url6, 403)
	g.send(t, "c", "POST", g.otherPath+"/tasks/"+testID(1)+"/pull-requests", url6, 404)
	quiet()
	op := g.newOp()
	for range 2 {
		g.sendOp(t, "b", "POST", link, op, url6, 200)
	}
	only(3, "studio/repo7#6:open:none:true")
	hook(githubEvent{repository: 7, number: 6, second: 2, title: "Renamed", branch: "tidy"})
	only(3, "studio/repo7#6:open:none:true")
	unlink := tasks + "/" + testID(1) + "/pull-requests/7/5"
	g.send(t, "c", "DELETE", unlink, "", 403)
	g.send(t, "b", "DELETE", tasks+"/"+testID(1)+"/pull-requests/x/5", "", 400)
	op = g.newOp()
	for range 2 {
		g.sendOp(t, "b", "DELETE", unlink, op, "", 204)
	}
	only(1, "")
	g.send(t, "b", "DELETE", unlink, "", 404)
	hook(githubEvent{repository: 7, number: 5, second: 20, title: "Search PLAT-1", branch: "feature/plat-1-search", merged: true})
	quiet()
	g.send(t, "b", "POST", tasks+"/"+testID(1)+"/pull-requests", `{"url":"https://github.com/studio/repo7/pull/5"}`, 200)
	only(1, "studio/repo7#5:merged:approved:true")

	// The same PR number in another repository, and the same ticket ID in another organization, stay separate.
	hook(githubEvent{repository: 8, number: 5, second: 1, title: "PLAT-1 elsewhere"})
	g.send(t, "c", "POST", g.otherPath+"/repositories", `{"repository":"studio/repo8"}`, 200)
	quiet()
	g.send(t, "a", "POST", repositories, `{"repository":"studio/repo8"}`, 200)
	only(1, "studio/repo7#5:merged:approved:true studio/repo8#5:open:none:false")
	other := g.send(t, "c", "GET", g.otherPath+"/changes", "", 200)["changes"].([]any)
	if got := links(other[0].(object)["task"].(object)); len(other) != 1 || got != "studio/repo8#5:open:none:false" {
		t.Fatalf("the other team sees %q", got)
	}

	g.send(t, "b", "DELETE", repositories+"/7", "", 403)
	g.send(t, "a", "DELETE", repositories+"/7", "", 204)
	got := changed()
	if len(got) != 2 || links(got[testID(1)]) != "studio/repo8#5:open:none:false" || links(got[testID(3)]) != "" {
		t.Fatalf("disconnecting must clear its pull requests: %v", got)
	}
	hook(githubEvent{repository: 7, number: 5, second: 30, title: "PLAT-1 again"})
	quiet()
	g.send(t, "a", "DELETE", tasks+"/"+testID(1), "", 204)
}

// Deliveries, connections, manual links and edits at the same time must neither
// deadlock nor leave a task without its link.
func TestConcurrentPullRequests(t *testing.T) {
	g := newGitHubSender(t)
	const count = 12
	for i := 1; i <= count; i++ {
		g.send(t, "a", "POST", g.path+"/tasks", newTask(i, ""), 200)
	}
	g.send(t, "c", "POST", g.otherPath+"/tasks", newTask(1, ""), 200)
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
			check("edit", g.do("b", "PATCH", g.path+"/tasks/"+testID(i), g.newOp(), `{"priority":1}`).Code, 200)
		})
	}
	connect := `{"repository":"studio/repo7"}`
	wg.Go(func() { check("connect", g.do("a", "POST", g.path+"/repositories", "", connect).Code, 200) })
	wg.Go(func() { check("connect", g.do("c", "POST", g.otherPath+"/repositories", "", connect).Code, 200) })
	wg.Wait()
	close(results)
	for problem := range results {
		t.Error(problem)
	}
	var linked int
	if err := g.pool.QueryRow(g.ctx, "SELECT count(*) FROM task_pull_requests").Scan(&linked); err != nil || linked != count+1 {
		t.Fatalf("%d links, want %d: %v", linked, count+1, err)
	}
}

// Comparing every task with every pull request took longer than a request may.
func TestConnectBusyRepository(t *testing.T) {
	g := newGitHubSender(t)
	g.deliver(githubEvent{repository: 7, number: 1, second: 1, title: "First"})
	team := strings.TrimPrefix(g.path, "/v1/teams/")
	for _, sql := range []string{
		`INSERT INTO tasks (team_id, id, ticket_number, title, status_id, rank, type, priority)
			SELECT $1, gen_random_uuid(), n, 'Task', 'todo', 'n', 'task', 0 FROM generate_series(1, 10000) n`,
		`INSERT INTO github_pull_requests (repository_id, number, repository, title, url, head_ref, state, draft, updated_at, ticket_refs)
			SELECT 7, n + 1, 'studio/repo7', 'Work', 'https://github.com', 'work', 'open', false, '2025-01-01',
				ARRAY['XPLAT-' || n, 'PLAT-' || CASE WHEN n <= 100 THEN n ELSE 999999999999999999 END]
			FROM generate_series(1, 10000) n JOIN teams t ON t.id = $1`,
	} {
		if _, err := g.pool.Exec(g.ctx, sql, team); err != nil {
			t.Fatal(err)
		}
	}
	g.send(t, "a", "POST", g.path+"/repositories", `{"repository":"studio/repo7"}`, 200)
	var linked, right int
	if err := g.pool.QueryRow(g.ctx, `SELECT count(*), count(*) FILTER (WHERE l.number = k.ticket_number + 1)
		FROM task_pull_requests l JOIN tasks k ON k.id = l.task_id`).Scan(&linked, &right); err != nil || linked != 100 || right != 100 {
		t.Fatalf("%d links, %d right, want 100: %v", linked, right, err)
	}
}
