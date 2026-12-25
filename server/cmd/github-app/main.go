// Command github-app registers a GitHub App for local development and saves its keys
// in .env, so nobody has to copy a private key by hand.
package main

import (
	"context"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"html/template"
	"io"
	"net"
	"net/http"
	"net/url"
	"os"
	"os/exec"
	"strings"
	"time"
)

const server = "http://127.0.0.1:8788"

var form = template.Must(template.New("form").Parse(`<!doctype html>
<html lang="en"><meta charset="utf-8"><title>Foglio GitHub App</title>
<style>:root{color-scheme:light dark}body{font:17px/1.5 system-ui;max-width:30rem;margin:18vh auto;padding:0 1.5rem}button{font:inherit;padding:.6rem 1.2rem}</style>
<h1>Set up GitHub for Foglio</h1><p>GitHub will show the app’s name. Choose <b>Create GitHub App</b> there. It can only read pull requests, repository details and organization members.</p>
<form method="post" action="https://github.com/settings/apps/new?state={{.State}}"><input type="hidden" name="manifest" value="{{.Manifest}}"><button>Continue to GitHub</button></form></html>`))

type registration struct {
	Slug          string `json:"slug"`
	ClientID      string `json:"client_id"`
	ClientSecret  string `json:"client_secret"`
	PrivateKey    string `json:"pem"`
	WebhookSecret string `json:"webhook_secret"`
}

func main() {
	if len(os.Args) != 2 {
		fmt.Fprintln(os.Stderr, "usage: github-app <path to .env>")
		os.Exit(2)
	}
	if err := run(os.Args[1]); err != nil {
		fmt.Fprintln(os.Stderr, "github-app:", err)
		os.Exit(1)
	}
}

func run(path string) error {
	saved, err := os.ReadFile(path)
	if err != nil && !errors.Is(err, os.ErrNotExist) {
		return err
	}
	if strings.Contains(string(saved), "GITHUB_APP_") {
		return fmt.Errorf("%s already has a GitHub App. Remove its GITHUB_APP_ lines to register another", path)
	}
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		return err
	}
	local, state := "http://"+listener.Addr().String(), rand.Text()
	manifest, err := json.Marshal(appManifest(local, "Foglio Dev "+rand.Text()[:6]))
	if err != nil {
		return err
	}
	result := make(chan error, 1)
	mux := http.NewServeMux()
	mux.HandleFunc("GET /{$}", func(w http.ResponseWriter, r *http.Request) {
		form.Execute(w, map[string]string{"State": state, "Manifest": string(manifest)})
	})
	mux.HandleFunc("GET /done", func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Query().Get("state") != state {
			http.Error(w, "This link is not from this setup.", http.StatusBadRequest)
			return
		}
		err := finish(r.Context(), path, saved, r.URL.Query().Get("code"))
		message := "Done. Close this page and run make dev-backend."
		if err != nil {
			message = "Setup failed. See the terminal."
		}
		fmt.Fprintln(w, message)
		select {
		case result <- err:
		default:
		}
	})
	web := &http.Server{Handler: mux, ReadHeaderTimeout: 5 * time.Second}
	go web.Serve(listener)
	fmt.Println("Opening", local, "in your browser. Press Control-C to stop.")
	exec.Command("open", local).Run()
	err = <-result
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer cancel()
	web.Shutdown(ctx)
	if err == nil {
		fmt.Println("Saved the GitHub App in", path+". Run make dev-backend to use it.")
	}
	return err
}

// appManifest asks for read access only. Its webhook is off because GitHub cannot reach
// a development Mac.
func appManifest(local, name string) map[string]any {
	return map[string]any{
		"name": name, "url": "https://github.com/Priyadharshan0903/Foglio", "public": false,
		"redirect_url": local + "/done", "callback_urls": []string{server + "/v1/github/callback"},
		"setup_url": server + "/v1/github/setup", "setup_on_update": true,
		"hook_attributes":     map[string]any{"url": "https://example.com/v1/webhooks/github", "active": false},
		"default_permissions": map[string]string{"pull_requests": "read", "metadata": "read", "members": "read"},
		"default_events":      []string{"pull_request", "pull_request_review"},
	}
}

func finish(ctx context.Context, path string, saved []byte, code string) error {
	req, err := http.NewRequestWithContext(ctx, "POST", "https://api.github.com/app-manifests/"+url.PathEscape(code)+"/conversions", nil)
	if err != nil {
		return err
	}
	req.Header.Set("Accept", "application/vnd.github+json")
	resp, err := (&http.Client{Timeout: 15 * time.Second}).Do(req)
	if err != nil {
		return errors.New("could not reach GitHub")
	}
	defer resp.Body.Close()
	var app registration
	if resp.StatusCode != http.StatusCreated {
		return fmt.Errorf("GitHub returned status %d", resp.StatusCode)
	}
	if err := json.NewDecoder(io.LimitReader(resp.Body, 1<<20)).Decode(&app); err != nil {
		return errors.New("GitHub returned an unexpected response")
	}
	return save(path, saved, app)
}

func save(path string, saved []byte, app registration) error {
	if app.Slug == "" || app.ClientID == "" || app.ClientSecret == "" || app.PrivateKey == "" {
		return errors.New("GitHub did not return every key")
	}
	text := string(saved)
	if text != "" && !strings.HasSuffix(text, "\n") {
		text += "\n"
	}
	// An existing secret stays, because webhook forwarding may be using it.
	if !strings.Contains(text, "GITHUB_WEBHOOK_SECRET=") && len(app.WebhookSecret) >= 32 {
		text += "GITHUB_WEBHOOK_SECRET=" + app.WebhookSecret + "\n"
	}
	text += "GITHUB_APP_SLUG=" + app.Slug + "\nGITHUB_APP_CLIENT_ID=" + app.ClientID + "\nGITHUB_APP_CLIENT_SECRET=" + app.ClientSecret +
		"\nGITHUB_APP_PRIVATE_KEY=" + base64.StdEncoding.EncodeToString([]byte(app.PrivateKey)) + "\n"
	temporary := path + ".new"
	if err := os.WriteFile(temporary, []byte(text), 0o600); err != nil {
		return err
	}
	return os.Rename(temporary, path)
}
