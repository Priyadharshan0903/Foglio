package main

import (
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/Priyadharshan0903/Foglio/server/internal/modules/github"
	"github.com/Priyadharshan0903/Foglio/server/internal/modules/inbox"
	"github.com/Priyadharshan0903/Foglio/server/internal/modules/orgs"
	"github.com/Priyadharshan0903/Foglio/server/internal/modules/projects"
	"github.com/Priyadharshan0903/Foglio/server/internal/modules/tasks"
)

func TestRejectInvalidConfig(t *testing.T) {
	for _, dsn := range []string{"", "  ", "postgres://private-dsn%"} {
		t.Setenv("DATABASE_URL", dsn)
		err := run(t.Context(), []string{"migrate"}, slog.Default())
		if err == nil || strings.Contains(err.Error(), "private-dsn") {
			t.Fatal("missing or invalid database configuration must fail without leaking credentials")
		}
	}
	t.Setenv("DATABASE_URL", "postgres://localhost/unused")
	t.Setenv("GITHUB_WEBHOOK_SECRET", "too-short")
	if err := run(t.Context(), nil, slog.Default()); err == nil || strings.Contains(err.Error(), "too-short") {
		t.Fatal("a short webhook secret must stop the server without being printed")
	}
	t.Setenv("GITHUB_WEBHOOK_SECRET", "")
	t.Setenv("GITHUB_APP_SLUG", "foglio")
	t.Setenv("GITHUB_APP_CLIENT_SECRET", "private-value")
	if err := run(t.Context(), nil, slog.Default()); err == nil || !strings.Contains(err.Error(), "GitHub App") || strings.Contains(err.Error(), "private-value") {
		t.Fatal("half a GitHub App setup must stop the server without being printed")
	}
	if err := run(t.Context(), []string{"unknown"}, slog.Default()); err == nil {
		t.Fatal("unsupported command accepted")
	}
}

func TestSignInFromEnv(t *testing.T) {
	const issuer, audience = "https://accounts.example.com", "https://api.example.com"
	for _, c := range []struct {
		name, issuer, audience string
		localDev, on, fails    bool
	}{
		{name: "not set up"},
		{name: "local development", localDev: true},
		{name: "set up", issuer: issuer, audience: audience, on: true},
		{name: "no audience", issuer: issuer, fails: true},
		{name: "no issuer", audience: audience, fails: true},
		{name: "both kinds of identity", issuer: issuer, audience: audience, localDev: true, fails: true},
	} {
		t.Setenv("FOGLIO_SIGN_IN_ISSUER", c.issuer)
		t.Setenv("FOGLIO_SIGN_IN_AUDIENCE", c.audience)
		people, err := signInFromEnv(c.localDev)
		if (people != nil) != c.on || (err != nil) != c.fails {
			t.Errorf("%s: got %v, %v", c.name, people != nil, err)
		}
	}
}

// Module tests connect the routes themselves, so this catches one missing from the real server.
func TestTeamRoutes(t *testing.T) {
	mux := http.NewServeMux()
	taskService := tasks.NewService(nil, github.PullRequests{}, projects.Named{}, inbox.Notifier{})
	addTeamRoutes(mux, nil, orgs.LocalDevice, taskService, github.NewService(nil, nil, taskService, slog.Default()), slog.Default())
	for _, route := range []string{
		"GET /v1/me", "GET /v1/orgs", "POST /v1/orgs", "POST /v1/orgs/{org}/teams", "GET /v1/orgs/{org}/members",
		"PATCH /v1/orgs/{org}/members/{user}", "DELETE /v1/orgs/{org}/members/{user}", "GET /v1/orgs/{org}/github",
		"POST /v1/orgs/{org}/github/connect", "POST /v1/orgs/{org}/github/refresh", "DELETE /v1/orgs/{org}/github/{installation}",
		"POST /v1/teams/{team}/invites", "POST /v1/invites/accept", "GET /v1/teams/{team}/statuses", "GET /v1/teams/{team}/changes",
		"POST /v1/teams/{team}/tasks", "PATCH /v1/teams/{team}/tasks/{task}", "DELETE /v1/teams/{team}/tasks/{task}",
		"POST /v1/teams/{team}/tasks/{task}/pull-requests", "DELETE /v1/teams/{team}/tasks/{task}/pull-requests/{repository}/{number}",
		"GET /v1/teams/{team}/repositories", "PUT /v1/teams/{team}/repositories/{repository}", "DELETE /v1/teams/{team}/repositories/{repository}",
		"POST /v1/teams/{team}/notes", "PATCH /v1/teams/{team}/notes/{note}", "DELETE /v1/teams/{team}/notes/{note}",
	} {
		method, path, _ := strings.Cut(route, " ")
		rec, req := httptest.NewRecorder(), httptest.NewRequest(method, strings.NewReplacer("{", "", "}", "").Replace(path), nil)
		mux.ServeHTTP(rec, req)
		if req.Pattern != route || rec.Code != http.StatusUnauthorized {
			t.Errorf("%s answered %d on %q, want 401 without a credential", route, rec.Code, req.Pattern)
		}
	}
}
