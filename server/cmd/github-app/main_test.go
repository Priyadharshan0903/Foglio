package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestSaveKeepsExistingSettings(t *testing.T) {
	path := filepath.Join(t.TempDir(), ".env")
	app := registration{Slug: "foglio", ClientID: "id", ClientSecret: "secret", PrivateKey: "line one\nline two\n", WebhookSecret: strings.Repeat("w", 40)}
	if err := save(path, []byte("GITHUB_WEBHOOK_SECRET=mine\nOTHER=1"), app); err != nil {
		t.Fatal(err)
	}
	raw, _ := os.ReadFile(path)
	info, _ := os.Stat(path)
	lines := strings.Split(strings.TrimSpace(string(raw)), "\n")
	if len(lines) != 6 || lines[0] != "GITHUB_WEBHOOK_SECRET=mine" || lines[1] != "OTHER=1" || info.Mode().Perm() != 0o600 {
		t.Fatalf("unexpected file (%v): %s", info.Mode(), raw)
	}
	if err := run(path); err == nil || !strings.Contains(err.Error(), "already has") {
		t.Fatalf("a second app must not replace the first: %v", err)
	}
	if err := save(path, raw, registration{Slug: "only"}); err == nil {
		t.Fatal("an incomplete answer must not be saved")
	}
}
