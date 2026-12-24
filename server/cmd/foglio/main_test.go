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
	if err := run(t.Context(), []string{"unknown"}, slog.Default()); err == nil {
		t.Fatal("unsupported command accepted")
	}
}
