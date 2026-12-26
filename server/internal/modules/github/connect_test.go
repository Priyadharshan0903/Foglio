package github_test

import (
	"crypto"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"fmt"
	"html"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"net/url"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/Priyadharshan0903/Foglio/server/internal/modules/github"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/githubapp"
	"github.com/Priyadharshan0903/Foglio/server/internal/testkit"
)

// fakeGitHub shares repositories 1...count of account "studio" as installation 70.
type fakeGitHub struct {
	*httptest.Server
	lock      sync.Mutex
	key       *rsa.PrivateKey
	challenge string
	repos     []int
	personal  bool
	person    int
	role      string
	state     string
	refuses   bool
	pulls     []object
	reviews   map[string][]object
	lists     int
	busy      bool
	asked     int
	suspended bool
	gone      bool
	down      bool
	dropped   int
	installed []int
}

func newFakeGitHub(t *testing.T) *fakeGitHub {
	t.Helper()
	key, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	f := &fakeGitHub{key: key, repos: []int{7, 8}, person: 500, role: "admin", state: "active"}
	f.Server = httptest.NewServer(http.HandlerFunc(f.serve))
	t.Cleanup(f.Close)
	return f
}

func (f *fakeGitHub) client(t *testing.T) *githubapp.Client {
	t.Helper()
	raw := pem.EncodeToMemory(&pem.Block{Type: "RSA PRIVATE KEY", Bytes: x509.MarshalPKCS1PrivateKey(f.key)})
	app, err := githubapp.New(githubapp.Config{Slug: "foglio-test", ClientID: "client", ClientSecret: "client-secret",
		PrivateKey: base64.StdEncoding.EncodeToString(raw), PublicURL: "http://127.0.0.1:8788", WebURL: f.URL, APIURL: f.URL})
	if err != nil {
		t.Fatal(err)
	}
	return app
}

func (f *fakeGitHub) set(change func(*fakeGitHub)) {
	f.lock.Lock()
	defer f.lock.Unlock()
	change(f)
}

func (f *fakeGitHub) signedByApp(header string) bool {
	parts := strings.Split(strings.TrimPrefix(header, "Bearer "), ".")
	if len(parts) != 3 {
		return false
	}
	signature, _ := base64.RawURLEncoding.DecodeString(parts[2])
	digest := sha256.Sum256([]byte(parts[0] + "." + parts[1]))
	claims, _ := base64.RawURLEncoding.DecodeString(parts[1])
	return rsa.VerifyPKCS1v15(&f.key.PublicKey, crypto.SHA256, digest[:], signature) == nil && strings.Contains(string(claims), `"iss":"client"`)
}

func (f *fakeGitHub) serve(w http.ResponseWriter, r *http.Request) {
	f.lock.Lock()
	defer f.lock.Unlock()
	if f.dropped > 0 {
		f.dropped--
		panic(http.ErrAbortHandler)
	}
	auth := r.Header.Get("Authorization")
	reply := func(v any) { json.NewEncoder(w).Encode(v) }
	list := func(repos []int) {
		page, _ := strconv.Atoi(r.URL.Query().Get("page"))
		out := []object{}
		for i := (page - 1) * 100; i < min(page*100, len(repos)); i++ {
			out = append(out, object{"id": repos[i], "full_name": fmt.Sprintf("studio/repo%d", repos[i]), "private": repos[i] == 8})
		}
		reply(object{"total_count": len(repos), "repositories": out})
	}
	switch path := r.URL.Path; {
	case f.down:
		w.WriteHeader(503)
	case path == "/login/oauth/access_token":
		var in map[string]string
		json.NewDecoder(r.Body).Decode(&in)
		proof := sha256.Sum256([]byte(in["code_verifier"]))
		if in["client_secret"] != "client-secret" || in["code"] != "good" || base64.RawURLEncoding.EncodeToString(proof[:]) != f.challenge {
			reply(object{"error": "bad_verification_code"})
			return
		}
		reply(object{"access_token": "user-token"})
	case f.gone, strings.HasPrefix(path, "/app/") && !strings.HasPrefix(path, "/app/installations/70"):
		w.WriteHeader(404)
	case path == "/app/installations/70" && f.signedByApp(auth):
		account := object{"id": 500, "login": "studio", "type": "Organization"}
		if f.personal {
			account["type"] = "User"
		}
		details := object{"account": account}
		if f.suspended {
			details["suspended_at"] = "2026-01-01T10:00:00Z"
		}
		reply(details)
	case path == "/app/installations/70/access_tokens" && f.signedByApp(auth) && r.Method == "POST":
		w.WriteHeader(201)
		reply(object{"token": "installation-token"})
	case path == "/installation/repositories" && auth == "Bearer installation-token":
		list(f.repos)
	case path == "/user/installations" && auth == "Bearer user-token":
		out := []object{}
		for _, id := range f.installed {
			out = append(out, object{"id": id, "account": object{"login": fmt.Sprintf("account%d", id)}})
		}
		reply(object{"total_count": len(out), "installations": out})
	case path == "/user" && auth == "Bearer user-token":
		reply(object{"id": f.person})
	case path == "/user/memberships/orgs/studio" && auth == "Bearer user-token":
		if f.refuses {
			w.WriteHeader(403)
			return
		}
		if f.role == "" {
			w.WriteHeader(404)
			return
		}
		reply(object{"state": f.state, "role": f.role})
	case f.busy && strings.HasSuffix(path, "/pulls"):
		id, _ := strconv.Atoi(strings.TrimSuffix(strings.TrimPrefix(path, "/repos/studio/repo"), "/pulls"))
		out := []object{}
		for i := range 100 {
			out = append(out, object{"number": i + 1, "title": "PLAT-1", "state": "open", "updated_at": "2026-01-01T09:00:00Z",
				"base": object{"repo": object{"id": id, "full_name": fmt.Sprintf("studio/repo%d", id)}}})
		}
		reply(out)
	case f.busy && strings.HasSuffix(path, "/reviews"):
		f.asked++
		reply([]object{})
	case path == "/repos/studio/repo7/pulls" && auth == "Bearer installation-token" && r.URL.Query().Get("state") == "all":
		f.lists++
		reply(f.pulls)
	case strings.HasSuffix(path, "/reviews") && auth == "Bearer installation-token":
		if f.reviews[path] == nil {
			w.WriteHeader(500)
			return
		}
		reply(f.reviews[path])
	case strings.HasPrefix(path, "/repos/"):
		reply([]object{})
	default:
		w.WriteHeader(401)
	}
}

type githubTeam struct {
	*githubSender
	fake     *fakeGitHub
	settings string
}

func newGitHubTeam(t *testing.T) *githubTeam {
	t.Helper()
	f := newFakeGitHub(t)
	s := testkit.NewTeamWith(t, f.client(t), slog.Default())
	github.RegisterPages(s.Mux, s.GitHub)
	github.RegisterWebhook(s.Mux, s.GitHub, webhookSecret)
	return &githubTeam{&githubSender{Team: s}, f, settingsPath(t, s, s.Path)}
}

func settingsPath(t *testing.T, s *testkit.Team, path string) string {
	t.Helper()
	var org string
	if err := s.Pool.QueryRow(s.Ctx, "SELECT org_id::text FROM teams WHERE id = $1", strings.TrimPrefix(path, "/v1/teams/")).Scan(&org); err != nil {
		t.Fatal(err)
	}
	return "/v1/orgs/" + org + "/github"
}

// browse follows no redirects and sends no credential, like the browser.
func (g *githubTeam) browse(method, target string, form url.Values) *httptest.ResponseRecorder {
	req := httptest.NewRequest(method, target, strings.NewReader(form.Encode()))
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	rec := httptest.NewRecorder()
	g.Mux.ServeHTTP(rec, req)
	return rec
}

func (g *githubTeam) begin(t *testing.T, device, org string) (state string) {
	t.Helper()
	link := g.Send(t, device, "POST", org+"/connect", "", 200)["url"].(string)
	u, _ := url.Parse(link)
	if u.Path != "/login/oauth/authorize" || len(u.Query().Get("state")) < 40 {
		t.Fatalf("unexpected sign-in link %s", link)
	}
	g.fake.set(func(f *fakeGitHub) { f.challenge = u.Query().Get("code_challenge") })
	return u.Query().Get("state")
}

func (g *githubTeam) pick(state string, installation int) *httptest.ResponseRecorder {
	rec := g.browse("GET", fmt.Sprintf("/v1/github/setup?setup_action=install&installation_id=%d&state=%s", installation, state), nil)
	if u, err := url.Parse(rec.Header().Get("Location")); err == nil && rec.Code == 303 {
		g.fake.set(func(f *fakeGitHub) { f.challenge = u.Query().Get("code_challenge") })
	}
	return rec
}

var confirmToken = regexp.MustCompile(`name="token" value="([^"]+)"`)

func (g *githubTeam) approve(t *testing.T, state string) url.Values {
	t.Helper()
	if rec := g.pick(state, 70); rec.Code != 303 {
		t.Fatalf("setup returned %d: %s", rec.Code, rec.Body)
	}
	rec := g.browse("GET", "/v1/github/callback?code=good&state="+state, nil)
	match := confirmToken.FindStringSubmatch(rec.Body.String())
	if rec.Code != 200 || match == nil {
		t.Fatalf("callback returned %d: %s", rec.Code, rec.Body)
	}
	return url.Values{"token": {match[1]}}
}

func (g *githubTeam) connect(t *testing.T, device, org string) {
	t.Helper()
	if rec := g.browse("POST", "/v1/github/confirm", g.approve(t, g.begin(t, device, org))); rec.Code != 200 {
		t.Fatalf("confirm returned %d: %s", rec.Code, rec.Body)
	}
}

func (g *githubTeam) access(t *testing.T, event string) int {
	t.Helper()
	return g.signed(event, `{"action":"any","installation":{"id":70}}`)
}

func names(list any) string {
	var out []string
	for _, raw := range list.([]any) {
		out = append(out, raw.(object)["name"].(string))
	}
	return strings.Join(out, " ")
}

func (g *githubTeam) shared(t *testing.T, device string) string {
	t.Helper()
	var out []string
	for _, raw := range g.Send(t, device, "GET", g.settings, "", 200)["accounts"].([]any) {
		account := raw.(object)
		out = append(out, fmt.Sprintf("%s[%s]", account["name"], names(account["repositories"])))
	}
	return strings.Join(out, " ")
}

func TestConnectGitHub(t *testing.T) {
	g := newGitHubTeam(t)
	testkit.Expect(t, g.Send(t, "b", "GET", g.settings, "", 200), object{"available": true, "accounts": []any{}})
	for _, device := range []string{"b", "c"} {
		g.Send(t, device, "POST", g.settings+"/connect", "", 403)
		g.Send(t, device, "POST", g.settings+"/refresh", "", 403)
		g.Send(t, device, "DELETE", g.settings+"/70", "", 403)
	}
	g.Send(t, "c", "GET", g.settings, "", 403)

	refused := func(what string, rec *httptest.ResponseRecorder, status int) {
		t.Helper()
		if rec.Code != status || confirmToken.MatchString(rec.Body.String()) || g.shared(t, "a") != "" {
			t.Fatalf("%s returned %d: %s", what, rec.Code, rec.Body)
		}
	}
	callback := func(state, code string) *httptest.ResponseRecorder {
		return g.browse("GET", "/v1/github/callback?code="+code+"&state="+state, nil)
	}
	refused("unknown state", g.pick("made-up", 70), 400)
	refused("no installation", g.pick(g.begin(t, "a", g.settings), 0), 400)
	first := g.begin(t, "a", g.settings)
	install := callback(first, "good")
	refused("nothing installed yet", install, 303)
	if link := install.Header().Get("Location"); !strings.Contains(link, "/apps/foglio-test/installations/new?state="+first) {
		t.Fatalf("a first connection went to %s", link)
	}
	refused("unknown confirmation", g.browse("POST", "/v1/github/confirm", url.Values{"token": {"x"}}), 400)
	try := func(what string, installation int, code string, status int, change, undo func(*fakeGitHub)) {
		t.Helper()
		state := g.begin(t, "a", g.settings)
		g.pick(state, installation)
		g.fake.set(change)
		refused(what, callback(state, code), status)
		g.fake.set(undo)
	}
	same := func(*fakeGitHub) {}
	try("cancelled", 70, "", 400, same, same)
	try("wrong code", 70, "bad", 502, same, same)
	try("someone else's installation", 71, "good", 400, same, same)
	try("wrong proof", 70, "good", 502, func(f *fakeGitHub) { f.challenge = "other" }, same)
	// Repositories shared later skip any check, so someone who does not own the account cannot connect it.
	owner := func(f *fakeGitHub) { f.role, f.state, f.personal, f.person = "admin", "active", false, 500 }
	try("a member of the GitHub organization", 70, "good", 403, func(f *fakeGitHub) { f.role = "member" }, owner)
	try("someone outside the GitHub organization", 70, "good", 403, func(f *fakeGitHub) { f.role = "" }, owner)
	try("an owner who has not accepted yet", 70, "good", 403, func(f *fakeGitHub) { f.state = "pending" }, owner)
	try("someone else's personal account", 70, "good", 403, func(f *fakeGitHub) { f.personal, f.person = true, 501 }, owner)
	try("an owner GitHub will not tell us about", 70, "good", 403, func(f *fakeGitHub) { f.refuses = true }, func(f *fakeGitHub) { f.refuses = false })
	try("nothing shared", 70, "good", 400, func(f *fakeGitHub) { f.repos = nil }, func(f *fakeGitHub) { f.repos = []int{7, 8} })
	try("suspended", 70, "good", 400, func(f *fakeGitHub) { f.suspended = true }, func(f *fakeGitHub) { f.suspended = false })
	try("GitHub down", 70, "good", 502, func(f *fakeGitHub) { f.down = true }, func(f *fakeGitHub) { f.down = false })

	old := g.begin(t, "a", g.settings)
	if _, err := g.Pool.Exec(g.Ctx, "UPDATE github_connection_attempts SET expires_at = now() - interval '1 second'"); err != nil {
		t.Fatal(err)
	}
	refused("expired", g.pick(old, 70), 400)

	// Approving is not enough: the page names the organization and asks.
	state := g.begin(t, "a", g.settings)
	rec := g.pick(state, 70)
	if link := rec.Header().Get("Location"); !strings.Contains(link, "code_challenge_method=S256") || !strings.Contains(link, url.QueryEscape("http://127.0.0.1:8788/v1/github/callback")) {
		t.Fatalf("unexpected sign-in link %s", link)
	}
	rec = callback(state, "good")
	if body := rec.Body.String(); !strings.Contains(body, "Connect GitHub to Studio?") || !strings.Contains(body, "studio is sharing 2 repositories") || g.shared(t, "a") != "" {
		t.Fatalf("unexpected confirmation: %s", body)
	}
	if rec.Header().Get("X-Frame-Options") != "DENY" || rec.Header().Get("Referrer-Policy") != "no-referrer" {
		t.Fatal("the confirmation page can be framed or leaks its address")
	}
	form := url.Values{"token": {confirmToken.FindStringSubmatch(rec.Body.String())[1]}}
	refused("repeated callback", callback(state, "good"), 400)
	refused("setup after the check", g.pick(state, 71), 400)
	results := make(chan int, 8)
	var wg sync.WaitGroup
	for range 8 {
		wg.Go(func() { results <- g.browse("POST", "/v1/github/confirm", form).Code })
	}
	wg.Wait()
	close(results)
	saved := 0
	for code := range results {
		if code == 200 {
			saved++
		} else if code != 400 {
			t.Fatalf("confirm returned %d", code)
		}
	}
	if saved != 1 || g.shared(t, "a") != "studio[studio/repo7 studio/repo8]" || g.shared(t, "b") != "studio[]" {
		t.Fatalf("%d saved, owner sees %q, member sees %q", saved, g.shared(t, "a"), g.shared(t, "b"))
	}
	var stored string
	if err := g.Pool.QueryRow(g.Ctx, "SELECT coalesce(string_agg(a::text, ''), '') FROM github_connection_attempts a").Scan(&stored); err != nil || strings.Contains(stored, state) {
		t.Fatalf("a link's secret is stored: %v", err)
	}

	// Someone who stopped being an owner while GitHub was open cannot finish.
	form = g.approve(t, g.begin(t, "a", g.settings))
	if _, err := g.Pool.Exec(g.Ctx, "UPDATE org_members SET role = 'admin' WHERE role = 'owner'"); err != nil {
		t.Fatal(err)
	}
	if rec := g.browse("POST", "/v1/github/confirm", form); rec.Code != 403 {
		t.Fatalf("a former owner got %d", rec.Code)
	}
	g.Send(t, "a", "DELETE", g.settings+"/70", "", 403)
}

func TestSharedRepositories(t *testing.T) {
	g := newGitHubTeam(t)
	otherOrg := settingsPath(t, g.Team, g.OtherPath)
	g.Send(t, "a", "POST", g.Path+"/tasks", testkit.NewTask(1, ""), 200)
	g.Send(t, "c", "POST", g.OtherPath+"/tasks", testkit.NewTask(1, ""), 200)
	g.deliver(githubEvent{repository: 7, number: 5, second: 1, title: "PLAT-1"})
	repo := func(path string, id int) string { return fmt.Sprintf("%s/repositories/%d", path, id) }
	g.Send(t, "a", "PUT", repo(g.Path, 7), "", 404)

	g.connect(t, "a", g.settings)
	g.Send(t, "b", "PUT", repo(g.Path, 7), "", 403)
	g.Send(t, "a", "PUT", repo(g.Path, 9), "", 404)
	g.Send(t, "a", "PUT", g.Path+"/repositories/x", "", 400)
	g.Send(t, "c", "PUT", repo(g.OtherPath, 7), "", 404)
	for range 2 {
		if got := names(g.Send(t, "a", "PUT", repo(g.Path, 7), "", 200)["repositories"]); got != "studio/repo7" {
			t.Fatalf("connected %q", got)
		}
	}
	g.Send(t, "a", "PUT", repo(g.Path, 8), "", 200)
	g.connect(t, "c", otherOrg)
	g.Send(t, "c", "PUT", repo(g.OtherPath, 7), "", 200)
	links := func(path, device string) int {
		t.Helper()
		changes := g.Send(t, device, "GET", path+"/changes", "", 200)["changes"].([]any)
		return len(changes[0].(object)["task"].(object)["pullRequests"].([]any))
	}
	if links(g.Path, "b") != 1 || links(g.OtherPath, "c") != 1 {
		t.Fatal("the pull request is not linked in both teams")
	}

	// GitHub is asked for the current list, so what an event says does not matter.
	g.fake.set(func(f *fakeGitHub) { f.repos = []int{7, 9} })
	if code := g.access(t, "installation_repositories"); code != 204 {
		t.Fatalf("event returned %d", code)
	}
	if got := g.shared(t, "a"); got != "studio[studio/repo7 studio/repo9]" {
		t.Fatalf("shared %q", got)
	}
	if got := names(g.Send(t, "a", "GET", g.Path+"/repositories", "", 200)["repositories"]); got != "studio/repo7" {
		t.Fatalf("the team still has %q", got)
	}
	g.fake.set(func(f *fakeGitHub) { f.down = true })
	g.Send(t, "a", "POST", g.settings+"/refresh", "", 502)
	if g.access(t, "installation") != 502 || g.shared(t, "a") != "studio[studio/repo7 studio/repo9]" {
		t.Fatal("an outage must not remove access")
	}
	g.fake.set(func(f *fakeGitHub) { f.down, f.repos = false, []int{7} })
	g.Send(t, "a", "POST", g.settings+"/refresh", "", 200)

	// Disconnecting one organization leaves the other alone.
	g.Send(t, "a", "DELETE", g.settings+"/70", "", 204)
	g.Send(t, "a", "DELETE", g.settings+"/70", "", 204)
	if links(g.Path, "b") != 0 || links(g.OtherPath, "c") != 1 || g.shared(t, "a") != "" {
		t.Fatal("disconnecting removed the wrong pull requests")
	}
	g.fake.set(func(f *fakeGitHub) { f.gone = true })
	if code := g.access(t, "installation"); code != 204 || links(g.OtherPath, "c") != 0 {
		t.Fatalf("uninstalling returned %d and kept pull requests", code)
	}
	var left int
	if err := g.Pool.QueryRow(g.Ctx, "SELECT (SELECT count(*) FROM github_installations) + (SELECT count(*) FROM team_repositories)").Scan(&left); err != nil || left != 0 {
		t.Fatalf("%d rows left: %v", left, err)
	}
	g.access(t, "installation")
}

// Sharing, removing and delivering at once must not deadlock, and a team must never
// keep a repository that GitHub no longer shares.
func TestConcurrentRepositoryAccess(t *testing.T) {
	g := newGitHubTeam(t)
	otherOrg := settingsPath(t, g.Team, g.OtherPath)
	g.connect(t, "a", g.settings)
	g.connect(t, "c", otherOrg)
	g.Send(t, "a", "POST", g.Path+"/tasks", testkit.NewTask(1, ""), 200)
	for round := range 12 {
		g.fake.set(func(f *fakeGitHub) { f.repos = []int{7, 8} })
		g.access(t, "installation")
		g.fake.set(func(f *fakeGitHub) { f.repos = []int{9} })
		var wg sync.WaitGroup
		run := func(device, method, path string) {
			wg.Go(func() {
				if rec := g.Do(device, method, path, "", ""); rec.Code >= 500 {
					body, _ := io.ReadAll(rec.Body)
					t.Errorf("%s %s returned %d: %s", method, path, rec.Code, body)
				}
			})
		}
		for _, id := range []string{"8", "7"} {
			run("a", "PUT", g.Path+"/repositories/"+id)
			run("c", "PUT", g.OtherPath+"/repositories/"+id)
		}
		run("a", "POST", g.settings+"/refresh")
		run("c", "POST", otherOrg+"/refresh")
		wg.Go(func() {
			if code := g.deliver(githubEvent{repository: 7, number: 5, second: round + 1, title: "PLAT-1"}); code != 204 {
				t.Errorf("delivery returned %d", code)
			}
		})
		wg.Wait()
		var kept int
		if err := g.Pool.QueryRow(g.Ctx, "SELECT count(*) FROM team_repositories").Scan(&kept); err != nil || kept != 0 {
			t.Fatalf("round %d kept %d repositories: %v", round, kept, err)
		}
	}
}

func TestImportPullRequests(t *testing.T) {
	g := newGitHubTeam(t)
	g.connect(t, "a", g.settings)
	for i := 1; i <= 3; i++ {
		g.Send(t, "a", "POST", g.Path+"/tasks", testkit.NewTask(i, ""), 200)
	}
	pull := func(number int, title, state, at string, merged any) object {
		return object{"number": number, "title": title, "body": nil, "html_url": fmt.Sprintf("https://github.com/studio/repo7/pull/%d", number),
			"state": state, "draft": false, "merged_at": merged, "updated_at": "2026-01-01T09:00:" + at + "Z", "head": object{"ref": "work"},
			"base": object{"repo": object{"id": 7, "full_name": "studio/renamed"}}}
	}
	review := func(id, user int, state, at string) object {
		return object{"id": id, "state": state, "submitted_at": "2026-01-01T08:00:" + at + "Z", "user": object{"id": user}}
	}
	reviews := func(n int) string { return fmt.Sprintf("/repos/studio/repo7/pulls/%d/reviews", n) }
	g.fake.set(func(f *fakeGitHub) {
		f.pulls = []object{pull(1, "PLAT-1 open", "open", "01", nil), pull(2, "PLAT-2 merged", "closed", "02", "2026-01-01T09:00:02Z"), pull(3, "Other", "open", "03", nil)}
		f.reviews = map[string][]object{
			reviews(1): {review(11, 1, "CHANGES_REQUESTED", "01"), review(12, 1, "COMMENTED", "02"), review(13, 1, "APPROVED", "03"),
				{"id": 14, "state": "PENDING", "user": object{"id": 2}}, {"id": 15, "state": "APPROVED", "submitted_at": "2026-01-01T08:00:04Z", "user": nil}},
			reviews(2): {},
		}
	})
	// An event that is newer than GitHub's answer wins.
	g.deliver(githubEvent{repository: 7, number: 2, second: 1, title: "PLAT-3 renamed"})
	g.Send(t, "a", "PUT", g.Path+"/repositories/7", "", 200)
	links := func() string {
		t.Helper()
		var out []string
		for _, raw := range g.Send(t, "b", "GET", g.Path+"/changes", "", 200)["changes"].([]any) {
			item := raw.(object)["task"].(object)
			for _, p := range item["pullRequests"].([]any) {
				out = append(out, fmt.Sprintf("%v:%v:%v:%v", item["ticketNumber"], p.(object)["number"], p.(object)["state"], p.(object)["review"]))
			}
		}
		sort.Strings(out)
		return strings.Join(out, " ")
	}
	if got := links(); got != "1:1:open:approved 3:2:open:none" {
		t.Fatalf("imported %q", got)
	}
	// Without its reviews a pull request is still saved, and connecting again picks up what was missed.
	g.Send(t, "a", "DELETE", g.Path+"/repositories/7", "", 204)
	g.fake.set(func(f *fakeGitHub) {
		f.pulls = append(f.pulls, pull(4, "PLAT-2 late", "open", "04", nil))
	})
	g.Send(t, "a", "PUT", g.Path+"/repositories/7", "", 200)
	if got := links(); got != "1:1:open:approved 2:4:open:none 3:2:open:none" {
		t.Fatalf("after a failed import: %q", got)
	}
	g.fake.set(func(f *fakeGitHub) { f.reviews[reviews(4)] = []object{review(41, 1, "APPROVED", "05")} })
	g.Send(t, "a", "PUT", g.Path+"/repositories/7", "", 200)
	if got := links(); got != "1:1:open:approved 2:4:open:approved 3:2:open:none" {
		t.Fatalf("after connecting again: %q", got)
	}
	// GitHub's answer has the current name, even when the saved one is old.
	var name string
	if err := g.Pool.QueryRow(g.Ctx, "SELECT repository FROM github_pull_requests WHERE repository_id = 7 AND number = 4").Scan(&name); err != nil || name != "studio/renamed" {
		t.Fatalf("the pull request belongs to %q: %v", name, err)
	}
	// After a rename, another repository can take the old name. Its pull requests must not be saved as this one's.
	other := pull(9, "PLAT-3 elsewhere", "open", "09", nil)
	other["base"] = object{"repo": object{"id": 9, "full_name": "studio/repo7"}}
	g.fake.set(func(f *fakeGitHub) { f.pulls, f.reviews[reviews(9)] = []object{other}, []object{} })
	g.Send(t, "a", "PUT", g.Path+"/repositories/7", "", 200)
	if got := links(); got != "1:1:open:approved 2:4:open:approved 3:2:open:none" {
		t.Fatalf("another repository's pull requests were imported: %q", got)
	}
}

func TestManyRepositories(t *testing.T) {
	g := newGitHubTeam(t)
	g.fake.set(func(f *fakeGitHub) {
		f.repos = nil
		for i := range 250 {
			f.repos = append(f.repos, i+1)
		}
	})
	g.connect(t, "a", g.settings)
	if n := len(strings.Fields(g.shared(t, "a"))); n != 250 {
		t.Fatalf("%d repositories, want 250", n)
	}
	share := func(n int) {
		g.fake.set(func(f *fakeGitHub) {
			f.repos = nil
			for i := range n {
				f.repos = append(f.repos, i+1)
			}
		})
	}
	share(1000)
	g.connect(t, "a", g.settings)
	if n := len(strings.Fields(g.shared(t, "a"))); n != 1000 {
		t.Fatalf("%d repositories, want 1000", n)
	}
	share(1001)
	if problem := g.Send(t, "a", "POST", g.settings+"/refresh", "", 400)["message"].(string); !strings.Contains(problem, "1,000") {
		t.Fatalf("refreshing too many repositories says %q", problem)
	}
	state := g.begin(t, "a", g.settings)
	g.pick(state, 70)
	if rec := g.browse("GET", "/v1/github/callback?code=good&state="+state, nil); rec.Code != 400 || !strings.Contains(rec.Body.String(), "1,000") {
		t.Fatalf("too many repositories returned %d: %s", rec.Code, rec.Body)
	}
}

func TestGitHubConnectionDrops(t *testing.T) {
	g := newGitHubTeam(t)
	drop := func(n int) { g.fake.set(func(f *fakeGitHub) { f.dropped = n }) }
	form := g.approve(t, g.begin(t, "a", g.settings))
	drop(99)
	rec := g.browse("POST", "/v1/github/confirm", form)
	if match := confirmToken.FindStringSubmatch(rec.Body.String()); rec.Code != 502 || match == nil || match[1] != form.Get("token") || !strings.Contains(rec.Body.String(), "Try again</button>") {
		t.Fatalf("an unreachable GitHub gave %d: %s", rec.Code, rec.Body)
	}
	drop(1)
	if rec := g.browse("POST", "/v1/github/confirm", form); rec.Code != 200 {
		t.Fatalf("one dropped connection gave %d: %s", rec.Code, rec.Body)
	}
	// Trying again cannot help once the app is gone.
	form = g.approve(t, g.begin(t, "a", g.settings))
	g.fake.set(func(f *fakeGitHub) { f.gone = true })
	if rec := g.browse("POST", "/v1/github/confirm", form); rec.Code != 400 || confirmToken.MatchString(rec.Body.String()) || !strings.Contains(rec.Body.String(), "isn’t sharing") {
		t.Fatalf("an app removed before Connect gave %d: %s", rec.Code, rec.Body)
	}
}

func TestConnectPersonalAccount(t *testing.T) {
	g := newGitHubTeam(t)
	g.fake.set(func(f *fakeGitHub) { f.personal, f.role = true, "" })
	g.connect(t, "a", g.settings)
	if got := g.shared(t, "a"); got != "studio[studio/repo7 studio/repo8]" {
		t.Fatalf("shared %q", got)
	}
}

func TestConnectInstalledApp(t *testing.T) {
	g := newGitHubTeam(t)
	g.fake.set(func(f *fakeGitHub) { f.installed = []int{70, 71} })
	choices := func(state string) string {
		t.Helper()
		rec := g.browse("GET", "/v1/github/callback?code=good&state="+state, nil)
		if rec.Code != 200 || confirmToken.MatchString(rec.Body.String()) || g.shared(t, "a") != "" {
			t.Fatalf("choosing an account returned %d: %s", rec.Code, rec.Body)
		}
		return html.UnescapeString(rec.Body.String())
	}
	state := g.begin(t, "a", g.settings)
	page := choices(state)
	for _, want := range []string{"/v1/github/setup?installation_id=70&state=" + state, "/v1/github/setup?installation_id=71&state=" + state, "/apps/foglio-test/installations/new?state=" + state} {
		if !strings.Contains(page, want) {
			t.Fatalf("missing %s in %s", want, page)
		}
	}
	if rec := g.browse("POST", "/v1/github/confirm", g.approve(t, state)); rec.Code != 200 {
		t.Fatalf("confirm returned %d: %s", rec.Code, rec.Body)
	}
	// An account that is already connected is not offered again.
	state = g.begin(t, "a", g.settings)
	rec := g.browse("GET", "/v1/github/callback?code=good&state="+state, nil)
	if body := rec.Body.String(); rec.Code != 200 || strings.Contains(body, "account70") || !strings.Contains(body, "account71") {
		t.Fatalf("adding an account returned %d: %s", rec.Code, body)
	}
	g.fake.set(func(f *fakeGitHub) { f.installed = []int{70} })
	rec = g.browse("GET", "/v1/github/callback?code=good&state="+g.begin(t, "a", g.settings), nil)
	if rec.Code != 303 || !strings.Contains(rec.Header().Get("Location"), "/installations/new?") {
		t.Fatalf("no account left returned %d", rec.Code)
	}
}

func TestCatchUp(t *testing.T) {
	g := newGitHubTeam(t)
	g.connect(t, "a", g.settings)
	for i := 1; i <= 3; i++ {
		g.Send(t, "a", "POST", g.Path+"/tasks", testkit.NewTask(i, ""), 200)
	}
	at := func(ago time.Duration) string { return time.Now().Add(-ago).UTC().Format(time.RFC3339) }
	pull := func(number int, title, state string, ago time.Duration) object {
		return object{"number": number, "title": title, "html_url": fmt.Sprintf("https://github.com/studio/repo7/pull/%d", number),
			"state": state, "updated_at": at(ago), "head": object{"ref": "work"}, "base": object{"repo": object{"id": 7, "full_name": "studio/repo7"}}}
	}
	reviews := func(n int) string { return fmt.Sprintf("/repos/studio/repo7/pulls/%d/reviews", n) }
	set := func(list ...object) {
		g.fake.set(func(f *fakeGitHub) {
			f.pulls, f.reviews = list, map[string][]object{reviews(1): {}, reviews(2): {}}
		})
	}
	cursor := 0.0
	// run catches up as if the last round was long ago, and returns the changed tasks.
	run := func() string {
		t.Helper()
		if _, err := g.Pool.Exec(g.Ctx, "UPDATE github_installation_repositories SET pulls_tried_at = now() - interval '1 hour'"); err != nil {
			t.Fatal(err)
		}
		if err := g.GitHub.CatchUp(g.Ctx); err != nil {
			t.Fatal(err)
		}
		page := g.Send(t, "b", "GET", fmt.Sprintf("%s/changes?after=%.0f", g.Path, cursor), "", 200)
		cursor = page["cursor"].(float64)
		var out []string
		for _, raw := range page["changes"].([]any) {
			item := raw.(object)["task"].(object)
			line := fmt.Sprintf("%v:", item["ticketNumber"])
			for _, p := range item["pullRequests"].([]any) {
				line += fmt.Sprintf("%v-%v-%v", p.(object)["number"], p.(object)["state"], p.(object)["review"])
			}
			out = append(out, line)
		}
		sort.Strings(out)
		return strings.Join(out, " ")
	}
	want := func(what, wanted string) {
		t.Helper()
		if got := run(); got != wanted {
			t.Fatalf("%s: got %q, want %q", what, got, wanted)
		}
	}
	lists := func() (n int) {
		g.fake.set(func(f *fakeGitHub) { n = f.lists })
		return n
	}
	set(pull(1, "PLAT-1 first", "open", time.Hour))
	want("no team uses the repository", "1: 2: 3:")
	if lists() != 0 {
		t.Fatal("a repository no team uses was checked")
	}
	g.Send(t, "a", "PUT", g.Path+"/repositories/7", "", 200)
	want("connecting", "1:1-open-none")

	set(pull(1, "PLAT-2 renamed", "open", 0))
	want("a missed rename", "1: 2:1-open-none")
	want("nothing new", "")

	// A round that cannot read the reviews saves the rest, and the next one asks for them again.
	for _, sql := range []string{"UPDATE github_installation_repositories SET pulls_checked_at = now() - interval '1 day' WHERE repository_id = 7",
		"UPDATE github_pull_requests SET updated_at = now() - interval '4 hours'"} {
		if _, err := g.Pool.Exec(g.Ctx, sql); err != nil {
			t.Fatal(err)
		}
	}
	approved := func(id int) []object {
		return []object{{"id": id, "state": "APPROVED", "submitted_at": at(time.Hour), "user": object{"id": 1}}}
	}
	set(pull(1, "PLAT-2 renamed", "closed", 3*time.Hour))
	g.fake.set(func(f *fakeGitHub) { f.reviews = nil })
	want("reviews unavailable", "2:1-closed-none")
	g.fake.set(func(f *fakeGitHub) { f.reviews = map[string][]object{reviews(1): approved(1)} })
	want("the next round", "2:1-closed-approved")

	set(pull(2, "PLAT-3 long before the last round", "open", 24*time.Hour))
	want("an old pull request", "")

	// A pull request linked by URL needs its reviews too, although it names no ticket.
	set(pull(2, "Untracked", "open", 0))
	want("no ticket", "")
	g.Send(t, "a", "POST", g.Path+"/tasks/"+testkit.ID(3)+"/pull-requests", `{"url":"https://github.com/studio/repo7/pull/2"}`, 200)
	g.fake.set(func(f *fakeGitHub) { f.reviews[reviews(2)] = approved(2) })
	want("a manual link", "3:2-open-approved")

	// If another repository took the old name, nothing is saved and the account is checked again.
	other := pull(3, "PLAT-1 elsewhere", "open", 0)
	other["base"] = object{"repo": object{"id": 9, "full_name": "studio/repo7"}}
	set(other)
	g.fake.set(func(f *fakeGitHub) { f.repos, f.reviews[reviews(3)] = []int{7}, []object{} })
	want("another repository", "")
	if got := g.shared(t, "a"); got != "studio[studio/repo7]" {
		t.Fatalf("the account was not checked again: %s", got)
	}

	before := lists()
	if err := g.GitHub.CatchUp(g.Ctx); err != nil || lists() != before {
		t.Fatalf("a repository was checked twice in a row, %v", err)
	}
	// Losing access without an event removes the pull requests.
	g.fake.set(func(f *fakeGitHub) { f.gone = true })
	want("uninstalled", "2: 3:")
	if got := g.shared(t, "a"); got != "" {
		t.Fatalf("still shares %s", got)
	}
}

func TestCatchUpSpreadsFullChecks(t *testing.T) {
	g := newGitHubTeam(t)
	g.fake.set(func(f *fakeGitHub) { f.repos = []int{7, 8, 9} })
	g.connect(t, "a", g.settings)
	for id := 7; id <= 9; id++ {
		g.Send(t, "a", "PUT", fmt.Sprintf("%s/repositories/%d", g.Path, id), "", 200)
	}
	g.fake.set(func(f *fakeGitHub) { f.busy = true })
	for round, want := range []int{100, 200, 300, 300} {
		if err := g.GitHub.CatchUp(g.Ctx); err != nil {
			t.Fatal(err)
		}
		var asked, checked int
		g.fake.set(func(f *fakeGitHub) { asked = f.asked })
		if err := g.Pool.QueryRow(g.Ctx, "SELECT count(pulls_checked_at) FROM github_installation_repositories").Scan(&checked); err != nil || asked != want || checked != want/100 {
			t.Fatalf("round %d: %d review lists and %d repositories, want %d and %d: %v", round+1, asked, checked, want, want/100, err)
		}
	}
}

// The connection is already saved by then, so a database error must not report that it failed.
func TestConnectWithoutFullCheck(t *testing.T) {
	g := newGitHubTeam(t)
	g.connect(t, "a", g.settings)
	if _, err := g.Pool.Exec(g.Ctx, "ALTER TABLE github_installation_repositories RENAME COLUMN pulls_checked_at TO unavailable"); err != nil {
		t.Fatal(err)
	}
	g.fake.set(func(f *fakeGitHub) { f.busy = true })
	g.Send(t, "a", "PUT", g.Path+"/repositories/7", "", 200)
	var saved int
	if err := g.Pool.QueryRow(g.Ctx, "SELECT count(*) FROM github_pull_requests").Scan(&saved); err != nil || saved != 100 {
		t.Fatalf("the import saved %d pull requests: %v", saved, err)
	}
}
