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
	if err := save(path, thisMac, []byte("GITHUB_WEBHOOK_SECRET=mine\nOTHER=1"), app); err != nil {
		t.Fatal(err)
	}
	raw, _ := os.ReadFile(path)
	info, _ := os.Stat(path)
	lines := strings.Split(strings.TrimSpace(string(raw)), "\n")
	if len(lines) != 6 || lines[0] != "GITHUB_WEBHOOK_SECRET=mine" || lines[1] != "OTHER=1" || info.Mode().Perm() != 0o600 {
		t.Fatalf("unexpected file (%v): %s", info.Mode(), raw)
	}
	if err := run(path, thisMac); err == nil || !strings.Contains(err.Error(), "already has") {
		t.Fatalf("a second app must not replace the first: %v", err)
	}
	if err := save(path, thisMac, raw, registration{Slug: "only"}); err == nil {
		t.Fatal("an incomplete answer must not be saved")
	}
}

func TestHostedServerGetsAPublicApp(t *testing.T) {
	const server = "https://foglio.example.com"
	app := appManifest("http://127.0.0.1:5000", server)
	hook := app["hook_attributes"].(map[string]any)
	if app["public"] != true || hook["active"] != true || hook["url"] != server+"/v1/webhooks/github" ||
		app["setup_url"] != server+"/v1/github/setup" || app["callback_urls"].([]string)[0] != server+"/v1/github/callback" ||
		app["redirect_url"] != "http://127.0.0.1:5000/done" {
		t.Fatalf("unexpected app: %v", app)
	}
	if app := appManifest("http://127.0.0.1:5000", thisMac); app["public"] != false || app["hook_attributes"].(map[string]any)["active"] != false {
		t.Fatalf("an app for this Mac must stay private: %v", app)
	}

	path := filepath.Join(t.TempDir(), ".env.hosted")
	made := registration{Slug: "foglio", ClientID: "id", ClientSecret: "secret", PrivateKey: "key"}
	if err := save(path, server, nil, made); err == nil {
		t.Fatal("a hosted server needs the webhook secret")
	}
	made.WebhookSecret = strings.Repeat("w", 40)
	if err := save(path, server, nil, made); err != nil {
		t.Fatal(err)
	}
	raw, _ := os.ReadFile(path)
	for _, line := range []string{"FOGLIO_PUBLIC_URL=" + server, "GITHUB_WEBHOOK_SECRET=" + made.WebhookSecret, "GITHUB_APP_SLUG=foglio"} {
		if !strings.Contains(string(raw), line+"\n") {
			t.Errorf("missing %s", strings.SplitN(line, "=", 2)[0])
		}
	}
}

func TestHostedAddress(t *testing.T) {
	for address, want := range map[string]bool{
		"https://foglio.example.com": true, "https://foglio.example.com:8443": true,
		"http://foglio.example.com": false, "foglio.example.com": false, "https://": false, "": false,
		"https://foglio.example.com/v1": false, "https://foglio.example.com?a=1": false, "https://me@foglio.example.com": false,
	} {
		if hosted(address) != want {
			t.Errorf("%q: want %v", address, want)
		}
	}
}
