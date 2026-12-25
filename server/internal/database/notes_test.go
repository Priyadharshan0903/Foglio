package database_test

import (
	"fmt"
	"strings"
	"testing"
)

func newNote(id int, extra string) string {
	return fmt.Sprintf(`{"id":%q,"folder":"Platform"%s}`, testID(id), extra)
}

func TestNotes(t *testing.T) {
	s := newSyncTeam(t)
	notes := s.path + "/notes"
	one := notes + "/" + testID(1)
	get := func(result object, key string) object {
		t.Helper()
		item, ok := result[key].(object)
		if !ok {
			t.Fatalf("missing %s in %v", key, result)
		}
		return item
	}
	patch := func(device, body string) object {
		t.Helper()
		return s.send(t, device, "PATCH", one, body, 200)
	}

	createOp := s.newOp()
	first := s.sendOp(t, "a", "POST", notes, createOp, newNote(1, `,"title":"Plan","body":"# Plan\n"`), 200)
	expect(t, get(first, "note"), object{"id": testID(1), "title": "Plan", "body": "# Plan\n", "folder": "Platform",
		"pin": nil, "trashed": false, "trashedAt": nil, "conflictOf": nil, "version": 1.0})
	s.sendOp(t, "a", "POST", notes, createOp, newNote(1, ""), 200)
	s.sendOp(t, "a", "POST", s.path+"/tasks", createOp, newTask(1, ""), 409)
	s.send(t, "a", "POST", notes, newNote(1, ""), 409)
	for _, body := range []string{
		`{}`, fmt.Sprintf(`{"id":%q}`, testID(2)), newNote(2, `,"folder":" "`), newNote(2, `,"title":null`), newNote(2, `,"trashed":null`),
		newNote(2, `,"body":"a\u0000b"`), newNote(2, `,"conflictOf":"`+testID(1)+`"`), newNote(2, `,"body":"`+strings.Repeat("x", 262_145)+`"`),
	} {
		s.send(t, "a", "POST", notes, body, 400)
	}
	for _, c := range []struct{ method, path, body string }{
		{"POST", notes, newNote(9, "")}, {"PATCH", one, `{"title":"Taken"}`}, {"DELETE", one, ""},
	} {
		s.send(t, "c", c.method, c.path, c.body, 403)
	}
	s.send(t, "c", "PATCH", s.otherPath+"/notes/"+testID(1), `{"title":"Taken"}`, 404)

	patch("a", `{"title":"Roadmap"}`)
	patch("a", `{"body":"A","baseVersion":1}`)
	s.send(t, "b", "PATCH", one, `{"body":"B"}`, 400)

	// b edited version 1 offline. a's text stays, b's becomes a copy, and a retry finds that copy.
	conflictOp := s.newOp()
	for range 2 {
		result := s.sendOp(t, "b", "PATCH", one, conflictOp, `{"body":"B","pin":"PLAT-1","baseVersion":1}`, 200)
		expect(t, get(result, "note"), object{"body": "A", "title": "Roadmap", "pin": "PLAT-1", "version": 4.0})
		expect(t, get(result, "conflictCopy"), object{"id": conflictOp, "body": "B", "title": "Roadmap", "conflictOf": testID(1)})
	}
	if _, conflicted := patch("b", `{"body":"A","baseVersion":1}`)["conflictCopy"]; conflicted {
		t.Fatal("the same text is not a conflict")
	}
	expect(t, get(patch("b", `{"body":"C","baseVersion":3}`), "note"), object{"body": "C"})
	page := s.send(t, "a", "GET", s.path+"/changes", "", 200)
	changes := page["changes"].([]any)
	if len(changes) != 2 {
		t.Fatalf("want the note and one copy: %v", changes)
	}
	expect(t, changes[0].(object), object{"kind": "note", "id": conflictOp})
	expect(t, changes[1].(object)["note"].(object), object{"id": testID(1), "body": "C"})

	s.send(t, "a", "DELETE", one, "", 409)
	trashed := get(patch("a", `{"trashed":true}`), "note")["trashedAt"]
	if trashed == nil {
		t.Fatal("moving to the trash must set its time")
	}
	expect(t, get(patch("b", `{"title":"Old"}`), "note"), object{"trashedAt": trashed})
	expect(t, get(patch("b", `{"trashed":false}`), "note"), object{"trashedAt": nil, "body": "C"})
	s.send(t, "a", "DELETE", one, "", 409)
	patch("a", `{"trashed":true}`)
	deleteOp := s.newOp()
	s.sendOp(t, "a", "DELETE", one, deleteOp, "", 204)
	s.sendOp(t, "a", "DELETE", one, deleteOp, "", 204)
	s.send(t, "b", "PATCH", one, `{"title":"Back"}`, 404)
	s.send(t, "a", "POST", notes, newNote(1, ""), 409)
	expect(t, get(s.send(t, "a", "PATCH", notes+"/"+conflictOp, `{"title":"Mine"}`, 200), "note"), object{"conflictOf": nil, "body": "B"})
	page = s.send(t, "b", "GET", fmt.Sprintf("%s/changes?after=%.0f", s.path, page["cursor"]), "", 200)
	expect(t, page["changes"].([]any)[0].(object), object{"id": testID(1), "kind": "note"})
	if _, ok := page["changes"].([]any)[0].(object)["note"]; ok {
		t.Fatal("a deleted note must be sent without content")
	}
}
