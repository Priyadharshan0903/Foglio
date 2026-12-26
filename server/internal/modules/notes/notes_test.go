package notes_test

import (
	"fmt"
	"strings"
	"testing"

	"github.com/Priyadharshan0903/Foglio/server/internal/testkit"
)

func newNote(id int, extra string) string {
	return fmt.Sprintf(`{"id":%q,"folder":"Platform"%s}`, testkit.ID(id), extra)
}

func TestNotes(t *testing.T) {
	s := testkit.NewTeam(t)
	notes := s.Path + "/notes"
	one := notes + "/" + testkit.ID(1)
	get := func(result testkit.Object, key string) testkit.Object {
		t.Helper()
		item, ok := result[key].(testkit.Object)
		if !ok {
			t.Fatalf("missing %s in %v", key, result)
		}
		return item
	}
	patch := func(device, body string) testkit.Object {
		t.Helper()
		return s.Send(t, device, "PATCH", one, body, 200)
	}

	createOp := s.NewOp()
	first := s.SendOp(t, "a", "POST", notes, createOp, newNote(1, `,"title":"Plan","body":"# Plan\n"`), 200)
	testkit.Expect(t, get(first, "note"), testkit.Object{"id": testkit.ID(1), "title": "Plan", "body": "# Plan\n", "folder": "Platform",
		"pin": nil, "trashed": false, "trashedAt": nil, "conflictOf": nil, "version": 1.0})
	s.SendOp(t, "a", "POST", notes, createOp, newNote(1, ""), 200)
	s.SendOp(t, "a", "POST", s.Path+"/tasks", createOp, `{"id":"`+testkit.ID(1)+`","title":"Task","statusId":"todo","rank":"n"}`, 409)
	s.Send(t, "a", "POST", notes, newNote(1, ""), 409)
	for _, body := range []string{
		`{}`, fmt.Sprintf(`{"id":%q}`, testkit.ID(2)), newNote(2, `,"folder":" "`), newNote(2, `,"title":null`), newNote(2, `,"trashed":null`),
		newNote(2, `,"body":"a\u0000b"`), newNote(2, `,"conflictOf":"`+testkit.ID(1)+`"`), newNote(2, `,"body":"`+strings.Repeat("x", 262_145)+`"`),
	} {
		s.Send(t, "a", "POST", notes, body, 400)
	}
	for _, c := range []struct{ method, path, body string }{
		{"POST", notes, newNote(9, "")}, {"PATCH", one, `{"title":"Taken"}`}, {"DELETE", one, ""},
	} {
		s.Send(t, "c", c.method, c.path, c.body, 403)
	}
	s.Send(t, "c", "PATCH", s.OtherPath+"/notes/"+testkit.ID(1), `{"title":"Taken"}`, 404)

	patch("a", `{"title":"Roadmap"}`)
	patch("a", `{"body":"A","baseVersion":1}`)
	s.Send(t, "b", "PATCH", one, `{"body":"B"}`, 400)

	// b edited version 1 offline. a's text stays, b's becomes a copy, and a retry finds that copy.
	conflictOp := s.NewOp()
	for range 2 {
		result := s.SendOp(t, "b", "PATCH", one, conflictOp, `{"body":"B","pin":"PLAT-1","baseVersion":1}`, 200)
		testkit.Expect(t, get(result, "note"), testkit.Object{"body": "A", "title": "Roadmap", "pin": "PLAT-1", "version": 4.0})
		testkit.Expect(t, get(result, "conflictCopy"), testkit.Object{"id": conflictOp, "body": "B", "title": "Roadmap", "conflictOf": testkit.ID(1)})
	}
	if _, conflicted := patch("b", `{"body":"A","baseVersion":1}`)["conflictCopy"]; conflicted {
		t.Fatal("the same text is not a conflict")
	}
	testkit.Expect(t, get(patch("b", `{"body":"C","baseVersion":3}`), "note"), testkit.Object{"body": "C"})
	page := s.Send(t, "a", "GET", s.Path+"/changes", "", 200)
	changes := page["changes"].([]any)
	if len(changes) != 2 {
		t.Fatalf("want the note and one copy: %v", changes)
	}
	testkit.Expect(t, changes[0].(testkit.Object), testkit.Object{"kind": "note", "id": conflictOp})
	testkit.Expect(t, changes[1].(testkit.Object)["note"].(testkit.Object), testkit.Object{"id": testkit.ID(1), "body": "C"})

	s.Send(t, "a", "DELETE", one, "", 409)
	trashed := get(patch("a", `{"trashed":true}`), "note")["trashedAt"]
	if trashed == nil {
		t.Fatal("moving to the trash must set its time")
	}
	testkit.Expect(t, get(patch("b", `{"title":"Old"}`), "note"), testkit.Object{"trashedAt": trashed})
	testkit.Expect(t, get(patch("b", `{"trashed":false}`), "note"), testkit.Object{"trashedAt": nil, "body": "C"})
	s.Send(t, "a", "DELETE", one, "", 409)
	patch("a", `{"trashed":true}`)
	deleteOp := s.NewOp()
	s.SendOp(t, "a", "DELETE", one, deleteOp, "", 204)
	s.SendOp(t, "a", "DELETE", one, deleteOp, "", 204)
	s.Send(t, "b", "PATCH", one, `{"title":"Back"}`, 404)
	s.Send(t, "a", "POST", notes, newNote(1, ""), 409)
	testkit.Expect(t, get(s.Send(t, "a", "PATCH", notes+"/"+conflictOp, `{"title":"Mine"}`, 200), "note"), testkit.Object{"conflictOf": nil, "body": "B"})
	page = s.Send(t, "b", "GET", fmt.Sprintf("%s/changes?after=%.0f", s.Path, page["cursor"]), "", 200)
	testkit.Expect(t, page["changes"].([]any)[0].(testkit.Object), testkit.Object{"id": testkit.ID(1), "kind": "note"})
	if _, ok := page["changes"].([]any)[0].(testkit.Object)["note"]; ok {
		t.Fatal("a deleted note must be sent without content")
	}
}
