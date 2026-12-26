package comments_test

import (
	"fmt"
	"testing"

	"github.com/Priyadharshan0903/Foglio/server/internal/testkit"
)

type fixture struct {
	*testkit.Team
	task string
}

func newFixture(t *testing.T) fixture {
	t.Helper()
	s := testkit.NewTeam(t)
	for id := 1; id <= 2; id++ {
		s.Send(t, "a", "POST", s.Path+"/tasks", testkit.NewTask(id, ""), 200)
	}
	return fixture{s, s.Path + "/tasks/" + testkit.ID(1)}
}

func (f fixture) comment(id int) string { return f.Path + "/comments/" + testkit.ID(id) }

func body(id, parent int, text string) string {
	if parent == 0 {
		return fmt.Sprintf(`{"id":%q,"body":%q}`, testkit.ID(id), text)
	}
	return fmt.Sprintf(`{"id":%q,"parentId":%q,"body":%q}`, testkit.ID(id), testkit.ID(parent), text)
}

func (f fixture) list(t *testing.T, query string) (found []testkit.Object, more bool) {
	t.Helper()
	page := f.Send(t, "b", "GET", f.task+"/comments"+query, "", 200)
	for _, comment := range page["comments"].([]any) {
		found = append(found, comment.(testkit.Object))
	}
	return found, page["hasMore"].(bool)
}

// changed returns the comments sent since the cursor. A deleted one is nil.
func (f fixture) changed(t *testing.T, after float64) (comments map[string]any, cursor float64) {
	t.Helper()
	page := f.Send(t, "b", "GET", fmt.Sprintf("%s/changes?kind=comment&after=%.0f", f.Path, after), "", 200)
	comments = map[string]any{}
	for _, change := range page["changes"].([]any) {
		comments[change.(testkit.Object)["id"].(string)] = change.(testkit.Object)["comment"]
	}
	return comments, page["cursor"].(float64)
}

func TestComments(t *testing.T) {
	f := newFixture(t)
	op := f.NewOp()
	for range 2 {
		testkit.Expect(t, f.SendOp(t, "a", "POST", f.task+"/comments", op, body(10, 0, "Why **now**?"), 200), testkit.Object{"id": testkit.ID(10), "taskId": testkit.ID(1),
			"parentId": nil, "authorId": f.UserA, "body": "Why **now**?", "editedAt": nil, "resolvedAt": nil, "deletedAt": nil})
	}
	testkit.Expect(t, f.Send(t, "b", "POST", f.task+"/comments", body(11, 10, "Because."), 200), testkit.Object{"parentId": testkit.ID(10), "authorId": f.UserB})
	if found, more := f.list(t, ""); len(found) != 2 || more || found[0]["id"] != testkit.ID(10) {
		t.Fatalf("want both, oldest first: %v", found)
	}

	f.Send(t, "a", "POST", f.task+"/comments", body(10, 0, "Again"), 409)
	f.Send(t, "a", "POST", f.task+"/comments", body(12, 11, "Deeper"), 400)
	f.Send(t, "a", "POST", f.task+"/comments", body(12, 404, "Lost"), 400)
	f.Send(t, "a", "POST", f.Path+"/tasks/"+testkit.ID(2)+"/comments", body(12, 10, "Other task"), 400)
	f.Send(t, "a", "POST", f.Path+"/tasks/"+testkit.ID(404)+"/comments", body(12, 0, "No task"), 404)
	for _, bad := range []string{`{}`, `{"body":"x"}`, body(12, 0, " \n"), `{"id":"` + testkit.ID(12) + `","body":null}`, `{"id":"` + testkit.ID(12) + `","body":"x","authorId":"` + f.UserB + `"}`} {
		f.Send(t, "a", "POST", f.task+"/comments", bad, 400)
	}

	f.Send(t, "a", "PATCH", f.comment(11), `{"body":"Not mine"}`, 403)
	if edited := f.Send(t, "b", "PATCH", f.comment(11), `{"body":"Because of the demo."}`, 200); edited["editedAt"] == nil {
		t.Fatalf("want an edit time: %v", edited)
	}
	f.Send(t, "b", "PATCH", f.comment(11), `{"body":" "}`, 400)
	f.Send(t, "b", "PATCH", f.comment(11), `{"resolved":true}`, 400)
	if resolved := f.Send(t, "b", "PATCH", f.comment(10), `{"resolved":true}`, 200); resolved["resolvedAt"] == nil || resolved["editedAt"] != nil {
		t.Fatalf("anyone can resolve a thread without editing it: %v", resolved)
	}
	testkit.Expect(t, f.Send(t, "a", "PATCH", f.comment(10), `{"resolved":false}`, 200), testkit.Object{"resolvedAt": nil})
	f.Send(t, "a", "PATCH", f.comment(10), `{"resolved":null}`, 400)
	f.Send(t, "a", "PATCH", f.comment(404), `{"resolved":true}`, 404)
}

func TestDeleteComments(t *testing.T) {
	f := newFixture(t)
	add := func(device string, id, parent int) {
		t.Helper()
		f.Send(t, device, "POST", f.task+"/comments", body(id, parent, "Text"), 200)
	}
	add("a", 10, 0)
	add("b", 11, 10)
	add("a", 12, 10)
	_, cursor := f.changed(t, 0)

	f.Send(t, "b", "DELETE", f.comment(10), "", 403)
	op := f.NewOp()
	for range 2 {
		f.SendOp(t, "a", "DELETE", f.comment(10), op, "", 204)
	}
	found, _ := f.list(t, "")
	if len(found) != 3 || found[0]["body"] != "" || found[0]["deletedAt"] == nil {
		t.Fatalf("a comment with replies keeps its place: %v", found)
	}
	f.Send(t, "a", "DELETE", f.comment(10), "", 404)
	f.Send(t, "a", "PATCH", f.comment(10), `{"body":"Back"}`, 404)
	add("b", 13, 10)

	// An admin can delete what someone else wrote.
	f.Send(t, "a", "DELETE", f.comment(11), "", 204)
	f.Send(t, "b", "DELETE", f.comment(13), "", 204)
	if found, _ = f.list(t, ""); len(found) != 2 {
		t.Fatalf("want the cleared comment and one reply: %v", found)
	}
	f.Send(t, "a", "DELETE", f.comment(12), "", 204)
	if found, _ = f.list(t, ""); len(found) != 0 {
		t.Fatalf("a cleared comment goes with its last reply: %v", found)
	}
	changed, _ := f.changed(t, cursor)
	if len(changed) != 4 {
		t.Fatalf("want every comment: %v", changed)
	}
	for id, content := range changed {
		if content != nil {
			t.Fatalf("%s must look deleted: %v", id, content)
		}
	}
	f.Send(t, "a", "POST", f.task+"/comments", body(10, 0, "Same ID"), 409)
}

func TestCommentsFollowTheTask(t *testing.T) {
	f := newFixture(t)
	f.Send(t, "b", "POST", f.task+"/comments", body(10, 0, "Text"), 200)
	f.Send(t, "a", "DELETE", f.task, "", 204)
	f.Send(t, "a", "GET", f.task+"/comments", "", 404)
	f.Send(t, "b", "POST", f.task+"/comments", body(11, 0, "Late"), 404)
	f.Send(t, "b", "PATCH", f.comment(10), `{"body":"Late"}`, 404)
	if changed, _ := f.changed(t, 0); len(changed) != 1 || changed[testkit.ID(10)] != nil {
		t.Fatalf("a comment is hidden with its task: %v", changed)
	}
	f.Send(t, "a", "POST", f.task+"/restore", "", 200)
	if found, _ := f.list(t, ""); len(found) != 1 {
		t.Fatalf("a comment is back with its task: %v", found)
	}
	f.Send(t, "a", "DELETE", f.task, "", 204)
	f.Send(t, "a", "DELETE", f.task+"?permanent=true", "", 204)
	var left int
	if err := f.Pool.QueryRow(f.Ctx, "SELECT count(*) FROM comments").Scan(&left); err != nil || left != 0 {
		t.Fatalf("%d comments left: %v", left, err)
	}
}

func TestCommentPages(t *testing.T) {
	f := newFixture(t)
	if _, err := f.Pool.Exec(f.Ctx, `INSERT INTO comments (team_id, id, task_id, author_id, body, created_at)
		SELECT team_id, ('00000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, id, $2, n::text, now() + n / 2 * interval '1 second'
		FROM tasks, generate_series(1000, 1204) n WHERE id = $1`, testkit.ID(1), f.UserA); err != nil {
		t.Fatal(err)
	}
	next, query := 1000, ""
	for page, size := range []int{100, 100, 5} {
		found, more := f.list(t, query)
		if len(found) != size || more != (page < 2) {
			t.Fatalf("page %d has %d comments, more: %v", page, len(found), more)
		}
		for _, comment := range found {
			if comment["id"] != testkit.ID(next) {
				t.Fatalf("got %v, want %d", comment["id"], next)
			}
			next++
		}
		query = "?after=" + found[size-1]["id"].(string)
	}
	f.Send(t, "a", "GET", f.task+"/comments?after=x", "", 400)
	f.Send(t, "a", "GET", f.task+"/comments?after="+testkit.ID(404), "", 404)
	f.Send(t, "a", "GET", f.Path+"/tasks/"+testkit.ID(2)+"/comments?after="+testkit.ID(1000), "", 404)
}

func TestWhoCanComment(t *testing.T) {
	f := newFixture(t)
	f.Send(t, "a", "POST", f.task+"/comments", body(10, 0, "Text"), 200)
	for _, c := range []struct{ method, path, body string }{
		{"GET", f.task + "/comments", ""}, {"POST", f.task + "/comments", body(11, 0, "x")}, {"PATCH", f.comment(10), `{"resolved":true}`}, {"DELETE", f.comment(10), ""},
	} {
		f.Send(t, "c", c.method, c.path, c.body, 403)
		f.Send(t, "", c.method, c.path, c.body, 401)
	}
	f.Send(t, "c", "PATCH", f.OtherPath+"/comments/"+testkit.ID(10), `{"resolved":true}`, 404)
	f.Send(t, "c", "POST", f.OtherPath+"/tasks/"+testkit.ID(1)+"/comments", body(11, 0, "x"), 404)
}
