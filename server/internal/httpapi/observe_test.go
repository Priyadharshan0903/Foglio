package httpapi

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/logging"
)

func TestObserve(t *testing.T) {
	var logs bytes.Buffer
	logger := logging.New(&logs)
	healthy := true
	mux := New(func(context.Context) error {
		if healthy {
			return nil
		}
		return errors.New("private")
	}, logger)
	mux.HandleFunc("GET /items/{item}", func(w http.ResponseWriter, _ *http.Request) { w.Write([]byte("{}")) })
	mux.HandleFunc("GET /fails", func(w http.ResponseWriter, r *http.Request) {
		writeError(r.Context(), w, logging.While("load item", errors.New("private")), logger)
	})
	mux.HandleFunc("GET /refused", func(w http.ResponseWriter, r *http.Request) {
		writeError(r.Context(), w, forbidden, logger)
	})
	mux.HandleFunc("GET /panics", func(http.ResponseWriter, *http.Request) { panic("private") })
	mux.HandleFunc("GET /index", func(_ http.ResponseWriter, r *http.Request) {
		_ = []int{}[len(r.URL.Path)]
	})
	mux.HandleFunc("GET /late", func(w http.ResponseWriter, _ *http.Request) {
		w.Write([]byte("half"))
		panic("private")
	})
	handler := Observe(mux, logger)

	send := func(ctx context.Context, path string) (rec *httptest.ResponseRecorder, aborted bool) {
		logs.Reset()
		rec = httptest.NewRecorder()
		defer func() { aborted = recover() != nil }()
		handler.ServeHTTP(rec, httptest.NewRequest("GET", path, nil).WithContext(ctx))
		return rec, false
	}
	gone, leave := context.WithCancel(t.Context())
	leave()
	for _, c := range []struct {
		name, path string
		ctx        context.Context
		status     int
		aborted    bool
		want       []string
	}{
		{name: "success", path: "/items/private?code=private", status: 200, want: []string{`"route":"GET /items/{item}","status":200,"ms":`}},
		{name: "unknown route", path: "/private", status: 404, want: []string{`"route":"unknown","status":404`}},
		{name: "refusal", path: "/refused", status: 403, want: []string{`"route":"GET /refused","status":403`}},
		{name: "failure", path: "/fails", status: 500, want: []string{`"msg":"request failed","cause":"load item: *errors.errorString"`, `"status":500`}},
		{name: "client left", path: "/fails", ctx: gone, status: 500, want: []string{`"level":"INFO","msg":"the client left before the answer"`}},
		{name: "panic", path: "/panics", status: 500, want: []string{`"msg":"request panicked","route":"GET /panics","cause":"string","stack":`, `"status":500`}},
		{name: "panic in Go", path: "/index", status: 500, want: []string{"index out of range"}},
		{name: "panic after the answer began", path: "/late", status: 200, aborted: true, want: []string{`"msg":"request panicked"`}},
	} {
		if c.ctx == nil {
			c.ctx = t.Context()
		}
		rec, aborted := send(c.ctx, c.path)
		id := rec.Header().Get("X-Request-Id")
		if rec.Code != c.status || aborted != c.aborted || len(id) != 16 {
			t.Errorf("%s: status %d, aborted %v, request ID %q", c.name, rec.Code, aborted, id)
		}
		for _, want := range c.want {
			if !strings.Contains(logs.String(), want) {
				t.Errorf("%s: %s is missing from the log: %s", c.name, want, logs.String())
			}
		}
		lines := strings.Count(logs.String(), "\n")
		if strings.Count(logs.String(), `"request_id":"`+id+`"`) != lines || strings.Contains(strings.ReplaceAll(logs.String(), "/private/", "/")+rec.Body.String(), "private") {
			t.Errorf("%s: every line needs the request ID and nothing private: %s", c.name, logs.String())
		}
		var problem struct{ Message string }
		if c.status == 500 && (json.Unmarshal(rec.Body.Bytes(), &problem) != nil || problem.Message != unexpected.Message) {
			t.Errorf("%s: unexpected answer %s", c.name, rec.Body)
		}
	}

	if send(t.Context(), "/healthz"); logs.Len() != 0 {
		t.Errorf("a passing health check was logged: %s", logs.String())
	}
	healthy = false
	if send(t.Context(), "/healthz"); !strings.Contains(logs.String(), `"status":503`) {
		t.Errorf("a failing health check was not logged: %s", logs.String())
	}
}
