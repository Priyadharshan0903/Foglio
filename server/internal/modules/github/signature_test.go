package github

import (
	"bytes"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

// Example values from GitHub's webhook validation guide.
func TestWebhookSignature(t *testing.T) {
	const secret, body = "It's a Secret to Everybody", "Hello, World!"
	const digest = "757107ea0eb2509fc211221cce984b8a37570b6d7586c22c46f4379c8b043e17"
	for _, tc := range []struct {
		name, secret, header, body string
		want                       bool
	}{
		{"valid", secret, "sha256=" + digest, body, true},
		{"missing", secret, "", body, false},
		{"no prefix", secret, digest, body, false},
		{"older algorithm", secret, "sha1=" + digest, body, false},
		{"not hexadecimal", secret, "sha256=zz", body, false},
		{"truncated", secret, "sha256=" + digest[:62], body, false},
		{"changed body", secret, "sha256=" + digest, body + " ", false},
		{"wrong secret", "another secret", "sha256=" + digest, body, false},
	} {
		if got := validSignature(tc.secret, tc.header, []byte(tc.body)); got != tc.want {
			t.Errorf("%s signature: got %v, want %v", tc.name, got, tc.want)
		}
	}
}

// The nil pool makes any database call panic, so refused requests cannot reach it.
func TestWebhookRefusesUnsignedRequests(t *testing.T) {
	var logs bytes.Buffer
	mux := http.NewServeMux()
	RegisterWebhook(mux, NewService(nil, nil, nil, slog.New(slog.NewJSONHandler(&logs, nil))), strings.Repeat("s", 32))
	for _, tc := range []struct {
		name, method, body string
		status             int
	}{
		{"unsigned", "POST", `{"private-title":true}`, 401},
		{"oversized", "POST", strings.Repeat("x", maxWebhookBytes+1), 413},
		{"wrong method", "GET", "", 405},
	} {
		rec := httptest.NewRecorder()
		req := httptest.NewRequest(tc.method, "/v1/webhooks/github", strings.NewReader(tc.body))
		req.Header.Set("X-GitHub-Event", "pull_request")
		mux.ServeHTTP(rec, req)
		if rec.Code != tc.status {
			t.Errorf("%s request returned %d, want %d", tc.name, rec.Code, tc.status)
		}
		if strings.Contains(logs.String()+rec.Body.String(), "private-title") {
			t.Errorf("%s request leaked its payload", tc.name)
		}
	}
}
