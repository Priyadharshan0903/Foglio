// Command github-app registers a GitHub App and saves its keys in a file, so nobody has
// to copy a private key by hand. Without a server address, the app is for this Mac.
package main

import (
	"context"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/webpage"
)

const thisMac = "http://127.0.0.1:8788"

const registerURL = "https://github.com/settings/apps/new?state="

type registration struct {
	Slug          string `json:"slug"`
	ClientID      string `json:"client_id"`
	ClientSecret  string `json:"client_secret"`
	PrivateKey    string `json:"pem"`
	WebhookSecret string `json:"webhook_secret"`
}

func main() {
	if len(os.Args) != 2 && len(os.Args) != 3 {
		fmt.Fprintln(os.Stderr, "usage: github-app <file for the keys> [https address of a hosted server]")
		os.Exit(2)
	}
	server := thisMac
	if len(os.Args) == 3 {
		server = strings.TrimSuffix(os.Args[2], "/")
	}
	if err := run(os.Args[1], server); err != nil {
		fmt.Fprintln(os.Stderr, "github-app:", err)
		os.Exit(1)
	}
}

func run(path, server string) error {
	if server != thisMac && !hosted(server) {
		return errors.New("the server address must look like https://foglio.example.com")
	}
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
	manifest, err := json.Marshal(appManifest(local, server))
	if err != nil {
		return err
	}
	result := make(chan error, 1)
	mux := http.NewServeMux()
	mux.HandleFunc("GET /{$}", func(w http.ResponseWriter, r *http.Request) {
		webpage.Render(w, webpage.Page{Title: "Set up GitHub for Foglio", Text: "GitHub will show the app’s name. Choose Create GitHub App there.",
			Facts: []string{"It can only read pull requests, repository details and organization members.", "It is for the server at " + server + ".", "The keys are saved in " + filepath.Base(path) + " on this Mac."},
			Form:  &webpage.Form{Action: registerURL + state, Name: "manifest", Value: string(manifest), Button: "Continue to GitHub"}})
	})
	mux.HandleFunc("GET /done", func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Query().Get("state") != state {
			http.Error(w, "This link is not from this setup.", http.StatusBadRequest)
			return
		}
		err := finish(r.Context(), path, server, saved, r.URL.Query().Get("code"))
		page := webpage.Page{Kind: webpage.Done, Title: "The GitHub App is ready", Text: "Close this page and go back to the terminal."}
		if err != nil {
			page = webpage.Page{Kind: webpage.Problem, Title: "Setup failed", Text: "See the terminal for the reason."}
		}
		webpage.Render(w, page)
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
		next := "Run make dev-backend to use it."
		if server != thisMac {
			next = "Add its lines to the server's settings, then delete the file."
		}
		fmt.Println("Saved the GitHub App in", path+".", next)
	}
	return err
}

func hosted(server string) bool {
	u, err := url.Parse(server)
	return err == nil && u.Scheme == "https" && u.Hostname() != "" && server == "https://"+u.Host
}

// appManifest asks for read access only. Anyone can install the app of a hosted server.
// On this Mac it stays private and without a webhook, because GitHub cannot reach it.
func appManifest(local, server string) map[string]any {
	name, hook, public := "Foglio Dev "+rand.Text()[:6], "https://example.com", server != thisMac
	if public {
		name, hook = "Foglio", server
	}
	return map[string]any{
		"name": name, "url": "https://github.com/Priyadharshan0903/Foglio", "public": public,
		"redirect_url": local + "/done", "callback_urls": []string{server + "/v1/github/callback"},
		"setup_url": server + "/v1/github/setup", "setup_on_update": true,
		"hook_attributes":     map[string]any{"url": hook + "/v1/webhooks/github", "active": public},
		"default_permissions": map[string]string{"pull_requests": "read", "metadata": "read", "members": "read"},
		"default_events":      []string{"pull_request", "pull_request_review"},
	}
}

func finish(ctx context.Context, path, server string, saved []byte, code string) error {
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
	return save(path, server, saved, app)
}

func save(path, server string, saved []byte, app registration) error {
	if app.Slug == "" || app.ClientID == "" || app.ClientSecret == "" || app.PrivateKey == "" || (server != thisMac && len(app.WebhookSecret) < 32) {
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
	if server != thisMac {
		text += "FOGLIO_PUBLIC_URL=" + server + "\n"
	}
	text += "GITHUB_APP_SLUG=" + app.Slug + "\nGITHUB_APP_CLIENT_ID=" + app.ClientID + "\nGITHUB_APP_CLIENT_SECRET=" + app.ClientSecret +
		"\nGITHUB_APP_PRIVATE_KEY=" + base64.StdEncoding.EncodeToString([]byte(app.PrivateKey)) + "\n"
	temporary := path + ".new"
	if err := os.WriteFile(temporary, []byte(text), 0o600); err != nil {
		return err
	}
	return os.Rename(temporary, path)
}
