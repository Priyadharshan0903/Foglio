package inbox_test

import (
	"fmt"
	"testing"

	"github.com/Priyadharshan0903/Foglio/server/internal/testkit"
)

type fixture struct {
	*testkit.Team
	task, subscription string
}

func newFixture(t *testing.T) fixture {
	t.Helper()
	s := testkit.NewTeam(t)
	s.Send(t, "a", "POST", s.Path+"/tasks", testkit.NewTask(1, ""), 200)
	task := s.Path + "/tasks/" + testkit.ID(1)
	return fixture{s, task, task + "/subscription"}
}

func (f fixture) inbox(t *testing.T, device, query string) (items []testkit.Object, unread float64) {
	t.Helper()
	page := f.Send(t, device, "GET", "/v1/inbox"+query, "", 200)
	for _, item := range page["notifications"].([]any) {
		items = append(items, item.(testkit.Object))
	}
	return items, page["unreadCount"].(float64)
}

// kinds returns what is in the inbox, newest first.
func (f fixture) kinds(t *testing.T, device string) (kinds string) {
	t.Helper()
	items, _ := f.inbox(t, device, "")
	for _, item := range items {
		kinds += item["kind"].(string) + " "
	}
	return kinds
}

func (f fixture) expect(t *testing.T, a, b string) {
	t.Helper()
	if gotA, gotB := f.kinds(t, "a"), f.kinds(t, "b"); gotA != a || gotB != b {
		t.Fatalf("got %q and %q, want %q and %q", gotA, gotB, a, b)
	}
}

func comment(id, parent int) string {
	if parent == 0 {
		return fmt.Sprintf(`{"id":%q,"body":"Text"}`, testkit.ID(id))
	}
	return fmt.Sprintf(`{"id":%q,"parentId":%q,"body":"Text"}`, testkit.ID(id), testkit.ID(parent))
}

func TestWhoIsNotified(t *testing.T) {
	f := newFixture(t)
	f.expect(t, "", "")
	op := f.NewOp()
	for range 2 {
		f.SendOp(t, "a", "PATCH", f.task, op, `{"assigneeId":"`+f.UserB+`"}`, 200)
	}
	f.expect(t, "", "assigned ")
	items, unread := f.inbox(t, "b", "")
	if unread != 1 {
		t.Fatalf("want one unread, got %v", unread)
	}
	testkit.Expect(t, items[0], testkit.Object{"kind": "assigned", "taskId": testkit.ID(1), "ticket": "PLAT-1", "assigneeId": f.UserB, "actorId": f.UserA,
		"commentId": nil, "commentText": nil, "statusName": nil, "readAt": nil})

	f.Send(t, "b", "PATCH", f.task, `{"statusId":"in_progress","title":"New title"}`, 200)
	items, _ = f.inbox(t, "a", "")
	testkit.Expect(t, items[0], testkit.Object{"kind": "status", "statusName": "In progress", "taskTitle": "New title"})
	f.Send(t, "b", "PATCH", f.task, `{"title":"Quiet"}`, 200)
	f.Send(t, "b", "PATCH", f.task, `{"assigneeId":null}`, 200)
	f.Send(t, "b", "PATCH", f.task, `{"statusId":"missing"}`, 400)
	f.expect(t, "status ", "assigned ")

	f.Send(t, "b", "POST", f.task+"/comments", comment(10, 0), 200)
	f.Send(t, "a", "POST", f.task+"/comments", comment(11, 10), 200)
	f.expect(t, "comment status ", "reply assigned ")
	items, _ = f.inbox(t, "a", "")
	testkit.Expect(t, items[0], testkit.Object{"commentId": testkit.ID(10), "commentText": "Text"})
	f.Send(t, "b", "DELETE", f.Path+"/comments/"+testkit.ID(10), "", 204)
	f.Send(t, "a", "DELETE", f.Path+"/comments/"+testkit.ID(11), "", 204)
	f.expect(t, "status ", "assigned ")

	// A new task tells only its assignee.
	f.Send(t, "a", "POST", f.Path+"/tasks", testkit.NewTask(2, `,"assigneeId":"`+f.UserB+`"`), 200)
	f.Send(t, "a", "POST", f.Path+"/tasks", testkit.NewTask(3, `,"assigneeId":"`+f.UserA+`"`), 200)
	f.expect(t, "status ", "assigned assigned ")

	f.Send(t, "a", "DELETE", f.Path+"/tasks/"+testkit.ID(2), "", 204)
	if _, unread := f.inbox(t, "b", ""); unread != 1 {
		t.Fatalf("a task in the trash is hidden, got %v unread", unread)
	}
	f.expect(t, "status ", "assigned ")
	f.Send(t, "a", "POST", f.Path+"/tasks/"+testkit.ID(2)+"/restore", "", 200)
	f.expect(t, "status ", "assigned assigned ")
}

func TestSubscriptions(t *testing.T) {
	f := newFixture(t)
	testkit.Expect(t, f.Send(t, "a", "GET", f.subscription, "", 200), testkit.Object{"subscribed": true, "userIds": []any{f.UserA}})
	testkit.Expect(t, f.Send(t, "b", "GET", f.subscription, "", 200), testkit.Object{"subscribed": false})
	for range 2 {
		testkit.Expect(t, f.Send(t, "b", "PUT", f.subscription, "", 200), testkit.Object{"subscribed": true})
	}
	f.Send(t, "a", "PATCH", f.task, `{"statusId":"done"}`, 200)
	f.expect(t, "", "status ")
	for range 2 {
		testkit.Expect(t, f.Send(t, "b", "DELETE", f.subscription, "", 200), testkit.Object{"subscribed": false, "userIds": []any{f.UserA}})
	}

	// Nothing subscribes someone again but themselves.
	f.Send(t, "b", "POST", f.task+"/comments", comment(10, 0), 200)
	f.Send(t, "a", "PATCH", f.task, `{"assigneeId":"`+f.UserB+`","statusId":"todo"}`, 200)
	f.expect(t, "comment ", "status ")
	f.Send(t, "b", "PUT", f.subscription, "", 200)
	f.Send(t, "a", "PATCH", f.task, `{"statusId":"done"}`, 200)
	f.expect(t, "comment ", "status status ")
	f.Send(t, "a", "GET", f.Path+"/tasks/"+testkit.ID(404)+"/subscription", "", 404)
	f.Send(t, "a", "PUT", f.Path+"/tasks/x/subscription", "", 400)
}

func TestReadMarks(t *testing.T) {
	f := newFixture(t)
	f.Send(t, "b", "PUT", f.subscription, "", 200)
	for n := range 60 {
		f.Send(t, "a", "PATCH", f.task, fmt.Sprintf(`{"statusId":%q}`, []string{"done", "todo"}[n%2]), 200)
	}
	items, unread := f.inbox(t, "b", "")
	if len(items) != 50 || unread != 60 {
		t.Fatalf("got %d of %v", len(items), unread)
	}
	id := func(item testkit.Object) string { return fmt.Sprintf("%.0f", item["id"].(float64)) }
	rest, _ := f.inbox(t, "b", "?before="+id(items[49]))
	if len(rest) != 10 || rest[0]["id"].(float64) >= items[49]["id"].(float64) {
		t.Fatalf("got %d on the second page", len(rest))
	}

	one := "/v1/inbox/" + id(items[0])
	for range 2 {
		f.Send(t, "b", "PATCH", one, `{"read":true}`, 204)
	}
	if items, unread = f.inbox(t, "b", ""); unread != 59 || items[0]["readAt"] == nil {
		t.Fatalf("want one read, got %v", items[0])
	}
	f.Send(t, "b", "PATCH", one, `{"read":false}`, 204)
	f.Send(t, "b", "POST", "/v1/inbox/read", `{"upTo":`+id(items[1])+`}`, 204)
	if _, unread = f.inbox(t, "b", ""); unread != 1 {
		t.Fatalf("the newest was not seen yet, got %v unread", unread)
	}

	// An inbox belongs to one person.
	f.Send(t, "a", "PATCH", one, `{"read":true}`, 404)
	f.Send(t, "c", "PATCH", one, `{"read":true}`, 404)
	f.Send(t, "a", "POST", "/v1/inbox/read", `{"upTo":`+id(items[0])+`}`, 204)
	if _, unread = f.inbox(t, "b", ""); unread != 1 {
		t.Fatalf("someone else changed the inbox, got %v unread", unread)
	}
	for _, body := range []string{`{}`, `{"read":null}`, `{"read":true,"userId":"x"}`} {
		f.Send(t, "b", "PATCH", one, body, 400)
	}
	f.Send(t, "b", "POST", "/v1/inbox/read", `{}`, 400)
	f.Send(t, "b", "GET", "/v1/inbox?before=x", "", 400)

	// Only what was read long ago goes, and only when something new arrives.
	if _, err := f.Pool.Exec(f.Ctx, "UPDATE notifications SET read_at = now() - interval '91 days' WHERE read_at IS NOT NULL"); err != nil {
		t.Fatal(err)
	}
	f.Send(t, "a", "PATCH", f.task, `{"statusId":"done"}`, 200)
	if items, unread = f.inbox(t, "b", ""); len(items) != 2 || unread != 2 {
		t.Fatalf("got %d with %v unread, want the two new ones", len(items), unread)
	}
}

func TestLeavingTheTeam(t *testing.T) {
	f := newFixture(t)
	f.Send(t, "b", "PUT", f.subscription, "", 200)
	f.Send(t, "a", "PATCH", f.task, `{"statusId":"done"}`, 200)
	f.Send(t, "a", "DELETE", "/v1/orgs/"+f.Org+"/members/"+f.UserB, "", 204)
	f.Send(t, "a", "PATCH", f.task, `{"statusId":"todo"}`, 200)
	if items, unread := f.inbox(t, "b", ""); len(items) != 0 || unread != 0 {
		t.Fatalf("someone who left still has %v", items)
	}
}

func TestWhoCanSubscribe(t *testing.T) {
	f := newFixture(t)
	for _, method := range []string{"GET", "PUT", "DELETE"} {
		f.Send(t, "c", method, f.subscription, "", 403)
		f.Send(t, "", method, f.subscription, "", 401)
	}
	f.Send(t, "c", "GET", f.OtherPath+"/tasks/"+testkit.ID(1)+"/subscription", "", 404)
	f.Send(t, "", "GET", "/v1/inbox", "", 401)
	f.Send(t, "", "PATCH", "/v1/inbox/1", `{"read":true}`, 401)
	f.Send(t, "", "POST", "/v1/inbox/read", `{"upTo":1}`, 401)
}
