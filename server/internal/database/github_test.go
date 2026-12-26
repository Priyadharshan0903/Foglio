package database_test

import (
	"bytes"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"

	"github.com/Priyadharshan0903/Foglio/server/internal/database"
	"github.com/Priyadharshan0903/Foglio/server/internal/httpapi"
	"github.com/Priyadharshan0903/Foglio/server/internal/testkit"
)

const webhookSecret = "a-test-secret-with-at-least-32-characters"

func pullRequest(state, title, updated, extra string) string {
	return fmt.Sprintf(`{"action":"any","repository":{"id":7,"full_name":"studio/app"},"pull_request":{"number":42,
		"title":%q,"html_url":"https://github.com/studio/app/pull/42","state":%q,"draft":false,
		"updated_at":"2026-01-01T10:00:%sZ","head":{"ref":"PLAT-42-search"}%s}}`, title, state, updated, extra)
}

func review(action, state string, id, reviewer int, second string) string {
	event := pullRequest("open", "Search", second, "")
	return strings.TrimSuffix(event, "}") + fmt.Sprintf(`,"action":%q,"review":{"id":%d,"state":%q,
		"submitted_at":"2026-01-01T10:00:%sZ","user":{"id":%d}}}`, action, id, state, second, reviewer)
}

func TestGitHubWebhook(t *testing.T) {
	ctx, pool := testkit.Database(t)
	if err := database.Migrate(ctx, pool); err != nil {
		t.Fatal(err)
	}
	var logs bytes.Buffer
	mux := http.NewServeMux()
	httpapi.RegisterGitHubWebhook(mux, pool, webhookSecret, httpapi.NewGitHub(pool, nil, slog.Default()), slog.New(slog.NewJSONHandler(&logs, nil)))
	deliver := func(delivery, event, contentType, body string) *httptest.ResponseRecorder {
		mac := hmac.New(sha256.New, []byte(webhookSecret))
		mac.Write([]byte(body))
		req := httptest.NewRequest("POST", "/v1/webhooks/github", strings.NewReader(body))
		req.Header.Set("X-Hub-Signature-256", "sha256="+hex.EncodeToString(mac.Sum(nil)))
		req.Header.Set("X-GitHub-Event", event)
		req.Header.Set("X-GitHub-Delivery", delivery)
		req.Header.Set("Content-Type", contentType)
		rec := httptest.NewRecorder()
		mux.ServeHTTP(rec, req)
		return rec
	}
	request := func(delivery, event, contentType, body string, status int) {
		t.Helper()
		if rec := deliver(delivery, event, contentType, body); rec.Code != status {
			t.Fatalf("%s delivery returned %d, want %d: %s", event, rec.Code, status, rec.Body)
		}
	}
	id := func(n int) string { return fmt.Sprintf("00000000-0000-4000-8000-%012d", n) }
	next := 100
	send := func(event, body string) {
		t.Helper()
		next++
		request(id(next), event, "application/json", body, 204)
	}
	count := func(table string, want int) {
		t.Helper()
		var got int
		if err := pool.QueryRow(ctx, "SELECT count(*) FROM "+table).Scan(&got); err != nil || got != want {
			t.Fatalf("%s has %d rows, want %d: %v", table, got, want, err)
		}
	}
	expect := func(state, title string, merged bool) {
		t.Helper()
		var gotState, gotTitle, ref string
		var gotMerged bool
		err := pool.QueryRow(ctx, `SELECT state, title, head_ref, merged_at IS NOT NULL FROM github_pull_requests
			WHERE repository_id = 7 AND number = 42`).Scan(&gotState, &gotTitle, &ref, &gotMerged)
		if err != nil || gotState != state || gotTitle != title || ref != "PLAT-42-search" || gotMerged != merged {
			t.Fatalf("got %s %q merged=%v, want %s %q merged=%v: %v", gotState, gotTitle, gotMerged, state, title, merged, err)
		}
	}
	reviewState := func(reviewID int, want string) {
		t.Helper()
		var got string
		if err := pool.QueryRow(ctx, "SELECT state FROM github_reviews WHERE id = $1", reviewID).Scan(&got); err != nil || got != want {
			t.Fatalf("review %d is %q, want %q: %v", reviewID, got, want, err)
		}
	}

	opened := pullRequest("open", "Search", "10", "")
	request(id(1), "ping", "application/json", `{"zen":"Keep it simple."}`, 204)
	request(id(1), "pull_request", "application/x-www-form-urlencoded", opened, 415)
	request("not-a-uuid", "pull_request", "application/json", opened, 400)
	request(id(1), "pull_request", "application/json", `{"action":"opened"}`, 400)
	request(id(1), "pull_request_review", "application/json", opened, 400)
	count("github_deliveries", 0)

	// PostgreSQL rejects a NUL character. The failed delivery must stay retryable.
	request(id(1), "pull_request", "application/json", strings.Replace(opened, "Search", `private\u0000title`, 1), 500)
	count("github_deliveries", 0)
	if !strings.Contains(logs.String(), id(1)) || strings.Contains(logs.String(), "private") {
		t.Fatalf("failure log needs the delivery ID and no payload: %s", logs.String())
	}
	request(id(1), "pull_request", "application/json", opened, 204)
	expect("open", "Search", false)

	request(id(1), "pull_request", "application/json", pullRequest("open", "Repeated", "11", ""), 204)
	expect("open", "Search", false)
	count("github_deliveries", 1)

	send("pull_request", pullRequest("open", "Stale", "09", ""))
	expect("open", "Search", false)
	send("pull_request", pullRequest("closed", "Search", "20", `,"merged_at":"2026-01-01T10:00:20Z"`))
	expect("closed", "Search", true)
	send("pull_request", pullRequest("open", "Same second", "20", ""))
	expect("closed", "Search", true)

	send("pull_request_review", review("submitted", "approved", 1, 5, "12"))
	send("pull_request_review", review("submitted", "commented", 2, 5, "13"))
	send("pull_request_review", review("edited", "approved", 1, 5, "14"))
	count("github_reviews", 1)
	reviewState(1, "approved")
	send("pull_request_review", review("dismissed", "dismissed", 1, 5, "12"))
	reviewState(1, "dismissed")
	send("pull_request_review", review("dismissed", "dismissed", 3, 6, "15"))
	send("pull_request_review", review("submitted", "changes_requested", 3, 6, "15"))
	reviewState(3, "dismissed")
	expect("closed", "Search", true)

	codes := make([]int, 8)
	var copies sync.WaitGroup
	for i := range codes {
		copies.Go(func() {
			body := strings.Replace(opened, `"number":42`, `"number":43`, 1)
			codes[i] = deliver(id(2), "pull_request", "application/json", body).Code
		})
	}
	copies.Wait()
	for _, code := range codes {
		if code != 204 {
			t.Fatalf("concurrent copies returned %v", codes)
		}
	}
	count("github_deliveries WHERE id = '"+id(2)+"'", 1)
	count("github_pull_requests WHERE number = 43", 1)

	if _, err := pool.Exec(ctx, "UPDATE github_deliveries SET received_at = now() - interval '31 days'"); err != nil {
		t.Fatal(err)
	}
	send("pull_request", opened)
	count("github_deliveries", 1)
}
