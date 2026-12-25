package main

import (
	"log/slog"
	"strings"
	"testing"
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
