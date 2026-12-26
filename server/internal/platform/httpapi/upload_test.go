package httpapi_test

import (
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/Priyadharshan0903/Foglio/server/internal/testkit"
)

// readerFunc runs code at the moment the server reads a request body.
type readerFunc func([]byte) (int, error)

func (f readerFunc) Read(p []byte) (int, error) { return f(p) }

func TestSlowUploadDoesNotBlockTheTeam(t *testing.T) {
	s := testkit.NewTeam(t)
	for path, item := range map[string]func(int, string) string{s.Path + "/tasks": testkit.NewTask, s.Path + "/notes": testkit.NewNote} {
		s.Send(t, "a", "POST", path, item(1, ""), 200)

		body, other := strings.NewReader(`{"title":"Slow"}`), 0
		req := httptest.NewRequest("PATCH", path+"/"+testkit.ID(1), readerFunc(func(p []byte) (int, error) {
			if other == 0 {
				other = s.Do("b", "POST", path, s.NewOp(), item(2, "")).Code
			}
			return body.Read(p)
		}))
		req.Header.Set("Authorization", "Bearer "+strings.Repeat("a", 64))
		req.Header.Set("Idempotency-Key", s.NewOp())
		rec := httptest.NewRecorder()
		s.Mux.ServeHTTP(rec, req)
		if other != 200 || rec.Code != 200 {
			t.Fatalf("%s: a write during the upload returned %d and the upload returned %d, want 200 for both", path, other, rec.Code)
		}
		s.Send(t, "a", "PATCH", path+"/"+testkit.ID(1), `{"title":"`+strings.Repeat("x", 2<<20)+`"}`, 400)
	}
}
