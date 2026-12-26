package httpapi

import (
	"bytes"
	"context"
	"errors"
	"log/slog"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestHealth(t *testing.T) {
	for _, tc := range []struct {
		method, path string
		dbErr        error
		status       int
		body         string
	}{
		{"GET", "/healthz", nil, 200, `{"status":"ok"}`},
		{"GET", "/healthz", errors.New("private-dsn"), 503, `{"status":"unavailable"}`},
		{"POST", "/healthz", nil, 405, ""},
		{"GET", "/v1/teams", nil, 404, ""},
	} {
		var logs bytes.Buffer
		called := false
		handler := New(func(ctx context.Context) error {
			called = true
			if _, ok := ctx.Deadline(); !ok {
				t.Fatal("database check requires a deadline")
			}
			return tc.dbErr
		}, slog.New(slog.NewJSONHandler(&logs, nil)))
		rec := httptest.NewRecorder()
		handler.ServeHTTP(rec, httptest.NewRequest(tc.method, tc.path, nil))
		if rec.Code != tc.status || called != (tc.body != "") {
			t.Errorf("%s %s returned %d, database called=%v", tc.method, tc.path, rec.Code, called)
		}
		if tc.body != "" && (rec.Body.String() != tc.body || rec.Header().Get("Cache-Control") != "no-store" ||
			rec.Header().Get("Content-Type") != "application/json") {
			t.Errorf("unexpected health response: %s", rec.Body)
		}
		if strings.Contains(logs.String()+rec.Body.String(), "private-dsn") {
			t.Error("driver details leaked")
		}
	}
}
