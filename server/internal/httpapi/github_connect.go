package httpapi

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"errors"
	"html/template"
	"log/slog"
	"net/http"
	"net/url"
	"slices"
	"strconv"
	"strings"
	"time"

	"github.com/Priyadharshan0903/Foglio/server/internal/database/db"
	"github.com/Priyadharshan0903/Foglio/server/internal/githubapp"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgtype"
	"github.com/jackc/pgx/v5/pgxpool"
)

const githubTimeout = 12 * time.Second

var (
	githubOff         = &apiError{404, "GitHub isn’t set up on this Foglio server."}
	githubUnreachable = &apiError{502, "Foglio couldn’t reach GitHub. Try again."}
	ownersOnly        = &apiError{403, "Only an organization owner can connect or disconnect GitHub."}
	notShared         = &apiError{404, "This repository isn’t shared with Foglio on GitHub."}
	nothingShared     = &apiError{400, "This GitHub account isn’t sharing any repositories with Foglio."}
	tooManyShared     = &apiError{400, "Foglio supports up to 1,000 repositories for each GitHub account. Choose fewer on GitHub."}
)

var errOtherRepository = errors.New("this name now belongs to another repository")

type githubAccount struct {
	ID           int64              `json:"id"`
	Name         string             `json:"name"`
	Suspended    bool               `json:"suspended"`
	SettingsURL  string             `json:"settingsUrl"`
	Repositories []sharedRepository `json:"repositories"`
}

type sharedRepository struct {
	ID      int64  `json:"id"`
	Name    string `json:"name"`
	Private bool   `json:"private"`
}

// GitHub connects organizations to GitHub accounts. A nil app means this server has
// no GitHub App configured.
type GitHub struct {
	pool   *pgxpool.Pool
	app    *githubapp.Client
	logger *slog.Logger
}

func NewGitHub(pool *pgxpool.Pool, app *githubapp.Client, logger *slog.Logger) *GitHub {
	return &GitHub{pool, app, logger}
}

func secretToken() (token string, hash []byte) {
	var secret [32]byte
	rand.Read(secret[:])
	token = base64.RawURLEncoding.EncodeToString(secret[:])
	return token, tokenHash(token)
}

func tokenHash(token string) []byte {
	sum := sha256.Sum256([]byte(token))
	return sum[:]
}

func orgRole(r *http.Request, q *db.Queries, user pgtype.UUID) (org pgtype.UUID, role string, err error) {
	if org.Scan(r.PathValue("org")) != nil {
		return org, "", badInput
	}
	role, err = q.OrgRole(r.Context(), db.OrgRoleParams{OrgID: org, UserID: user})
	return org, role, orNotFound(err, forbidden)
}

// start signs the person in before anything else. GitHub's install page never returns to
// Foglio when the app is already installed, so callback has to look for that first.
func (g *GitHub) start(r *http.Request, q *db.Queries, user pgtype.UUID) (any, error) {
	org, role, err := orgRole(r, q, user)
	if err != nil {
		return nil, err
	}
	if role != "owner" {
		return nil, ownersOnly
	}
	if g.app == nil {
		return nil, githubOff
	}
	state, hash := secretToken()
	verifier, _ := secretToken()
	if err := q.StartGitHubConnection(r.Context(), db.StartGitHubConnectionParams{StateHash: hash, OrgID: org, UserID: user, Verifier: verifier}); err != nil {
		return nil, err
	}
	return map[string]string{"url": g.app.AuthorizeURL(state, verifier)}, nil
}

// show lists accounts for every member. Repository names can be private, so only
// people who can share them with a team see the list.
func (g *GitHub) show(r *http.Request, q *db.Queries, user pgtype.UUID) (any, error) {
	org, role, err := orgRole(r, q, user)
	if err != nil {
		return nil, err
	}
	return g.describe(r.Context(), q, org, role)
}

func (g *GitHub) describe(ctx context.Context, q *db.Queries, org pgtype.UUID, role string) (any, error) {
	accounts := []githubAccount{}
	if g.app != nil {
		rows, err := q.ListInstallations(ctx, org)
		if err != nil {
			return nil, err
		}
		for _, row := range rows {
			accounts = append(accounts, githubAccount{ID: row.ID, Name: row.Account, Suspended: row.Suspended, Repositories: []sharedRepository{},
				SettingsURL: g.app.SettingsURL(githubapp.Installation{ID: row.ID, Account: row.Account, Organization: row.Organization})})
		}
	}
	if role != "member" && len(accounts) > 0 {
		rows, err := q.ListInstallationRepositories(ctx, org)
		if err != nil {
			return nil, err
		}
		for _, row := range rows {
			if i := slices.IndexFunc(accounts, func(a githubAccount) bool { return a.ID == row.InstallationID }); i >= 0 {
				accounts[i].Repositories = append(accounts[i].Repositories, sharedRepository{row.RepositoryID, row.Name, row.Private})
			}
		}
	}
	return map[string]any{"available": g.app != nil, "accounts": accounts}, nil
}

// refresh asks GitHub again. Events do this too, but they cannot reach a development
// server and can be missed.
func (g *GitHub) refresh(r *http.Request, q *db.Queries, user pgtype.UUID) (any, error) {
	org, role, err := orgRole(r, q, user)
	if err != nil {
		return nil, err
	}
	if role == "member" {
		return nil, forbidden
	}
	if g.app == nil {
		return nil, githubOff
	}
	rows, err := q.ListInstallations(r.Context(), org)
	if err != nil {
		return nil, err
	}
	return afterCommit(func(ctx context.Context) (response any, err error) {
		for _, row := range rows {
			if err := g.update(ctx, row.ID); err != nil {
				return nil, err
			}
		}
		err = pgx.BeginFunc(ctx, g.pool, func(tx pgx.Tx) error {
			response, err = g.describe(ctx, db.New(tx), org, role)
			return err
		})
		return response, err
	}), nil
}

// importPullRequests loads what happened before the team connected the repository.
// Connecting it again repeats this, which also recovers missed events. The saved name can
// be old and belong to another repository by now, so each answer's ID is checked.
func (g *GitHub) importPullRequests(ctx context.Context, installation, id int64, name, ticketKey string) error {
	list, reviews, err := g.app.RecentPullRequests(ctx, installation, name, func(pr githubapp.PullRequest) bool {
		return slices.ContainsFunc(ticketRefs(pr.Title, pr.Body, pr.Head.Ref), func(ref string) bool { return strings.HasPrefix(ref, ticketKey+"-") })
	})
	if err != nil {
		return err
	}
	for _, pr := range list {
		if pr.Base.Repo.ID != id {
			return errOtherRepository
		}
		var decisions []githubapp.Review
		for _, r := range reviews[pr.Number] {
			r.State = strings.ToLower(r.State)
			if r.User != nil && (r.State == "approved" || r.State == "changes_requested" || r.State == "dismissed") {
				decisions = append(decisions, r)
			}
		}
		if err := pgx.BeginFunc(ctx, g.pool, func(tx pgx.Tx) error {
			return savePullRequest(ctx, db.New(tx), id, pr.Base.Repo.Name, pr, decisions)
		}); err != nil {
			return errors.New("could not save a pull request")
		}
	}
	return nil
}

// changed ignores installations that no organization uses.
func (g *GitHub) changed(ctx context.Context, id int64) error {
	known, err := db.New(g.pool).HasInstallation(ctx, id)
	if err != nil || !known {
		return err
	}
	return g.update(ctx, id)
}

// update saves what GitHub shares now. It never adds an installation nobody connected.
func (g *GitHub) update(ctx context.Context, id int64) error {
	started := time.Now()
	found, err := g.app.Installation(ctx, id)
	gone := errors.Is(err, githubapp.ErrNotFound)
	if err != nil && !gone {
		g.logger.Warn("github installation check failed", "installation", id, "error", err)
		if errors.Is(err, githubapp.ErrTooMany) {
			return tooManyShared
		}
		return githubUnreachable
	}
	return pgx.BeginFunc(ctx, g.pool, func(tx pgx.Tx) error {
		q := db.New(tx)
		checked, err := q.LockInstallation(ctx, id)
		if errors.Is(err, pgx.ErrNoRows) || (err == nil && gone && checked.Time.After(started)) {
			return nil
		}
		if err != nil {
			return err
		}
		if !gone {
			return saveInstallation(ctx, q, found)
		}
		removed, err := q.RemoveInstallationRepositories(ctx, db.RemoveInstallationRepositoriesParams{InstallationID: id, Keep: []int64{}})
		if err != nil {
			return err
		}
		if err := q.DeleteInstallation(ctx, id); err != nil {
			return err
		}
		return removeAccess(ctx, q, removed, pgtype.UUID{}, pgtype.UUID{})
	})
}

func saveInstallation(ctx context.Context, q *db.Queries, i githubapp.Installation) error {
	n, err := q.SaveInstallation(ctx, db.SaveInstallationParams{ID: i.ID, Account: i.Account, Organization: i.Organization,
		Suspended: i.Suspended, CheckedAt: pgtype.Timestamptz{Time: i.CheckedAt, Valid: true}})
	if err != nil || n == 0 {
		return err
	}
	list := db.SaveInstallationRepositoriesParams{InstallationID: i.ID, Ids: []int64{}, Names: []string{}, Private: []bool{}}
	for _, r := range i.Repositories {
		list.Ids, list.Names, list.Private = append(list.Ids, r.ID), append(list.Names, r.Name), append(list.Private, r.Private)
	}
	removed, err := q.RemoveInstallationRepositories(ctx, db.RemoveInstallationRepositoriesParams{InstallationID: i.ID, Keep: list.Ids})
	if err != nil {
		return err
	}
	if err := q.SaveInstallationRepositories(ctx, list); err != nil {
		return err
	}
	return removeAccess(ctx, q, removed, pgtype.UUID{}, pgtype.UUID{})
}

// removeAccess disconnects repositories from teams, in one organization or in all of
// them. Locks go repositories first, then teams, each in order, like every other write.
func removeAccess(ctx context.Context, q *db.Queries, repositories []int64, org, actor pgtype.UUID) error {
	which := db.ListConnectionsParams{Repositories: repositories, OrgID: org}
	connections, err := q.ListConnections(ctx, which)
	if err != nil || len(connections) == 0 {
		return err
	}
	teams := []pgtype.UUID{}
	for i, c := range connections {
		if i == 0 || connections[i-1].RepositoryID != c.RepositoryID {
			if err := q.LockRepository(ctx, c.RepositoryID); err != nil {
				return err
			}
		}
		teams = append(teams, c.TeamID)
	}
	if _, err := q.LockTeams(ctx, teams); err != nil {
		return err
	}
	for _, c := range connections {
		if err := dropRepository(ctx, q, c.TeamID, c.RepositoryID, actor); err != nil {
			return err
		}
	}
	return nil
}

func (g *GitHub) disconnect(r *http.Request, q *db.Queries, user pgtype.UUID) (any, error) {
	org, role, err := orgRole(r, q, user)
	if err != nil {
		return nil, err
	}
	id, err := strconv.ParseInt(r.PathValue("installation"), 10, 64)
	if err != nil || r.ContentLength != 0 {
		return nil, badInput
	}
	if role != "owner" {
		return nil, ownersOnly
	}
	ctx := r.Context()
	if _, err := q.LockInstallation(ctx, id); errors.Is(err, pgx.ErrNoRows) {
		return nil, nil
	} else if err != nil {
		return nil, err
	}
	repositories, err := q.ListInstallationRepositories(ctx, org)
	if err != nil {
		return nil, err
	}
	if n, err := q.DisconnectInstallation(ctx, db.DisconnectInstallationParams{OrgID: org, InstallationID: id}); err != nil || n == 0 {
		return nil, err
	}
	var shared []int64
	for _, row := range repositories {
		if row.InstallationID == id {
			shared = append(shared, row.RepositoryID)
		}
	}
	if err := removeAccess(ctx, q, shared, org, user); err != nil {
		return nil, err
	}
	return nil, q.DeleteUnusedInstallation(ctx, id)
}

var githubPage = template.Must(template.New("page").Parse(`<!doctype html>
<html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width">
<title>{{.Title}} · Foglio</title>
<style>:root{color-scheme:light dark}body{font:17px/1.5 system-ui;max-width:30rem;margin:18vh auto;padding:0 1.5rem}
h1{font-size:1.6rem;line-height:1.2}button{font:inherit;font-weight:600;padding:.6rem 1.2rem;border:0;border-radius:.6rem;background:#3f64a8;color:#fff}</style>
<h1>{{.Title}}</h1><p>{{.Text}}</p>
{{if .Token}}<form method="post" action="/v1/github/confirm"><input type="hidden" name="token" value="{{.Token}}"><button>{{or .Button "Connect"}}</button></form>
<p>If you didn’t start this in Foglio, close this page.</p>{{end}}{{range .Links}}<p><a href="{{.URL}}">{{.Name}}</a></p>{{end}}</html>`))

type browserPage struct {
	Title, Text, Token, Button string
	Links                      []pageLink
}

type pageLink struct{ Name, URL string }

func showPage(w http.ResponseWriter, status int, page browserPage) {
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.WriteHeader(status)
	githubPage.Execute(w, page)
}

// RegisterGitHubConnect adds the pages GitHub sends a browser back to. The browser has
// no Foglio sign-in, so the secret in each link stands for the owner who started it.
func RegisterGitHubConnect(mux *http.ServeMux, g *GitHub) {
	const expired = "This link has expired or was already used. Go back to Foglio and choose Connect GitHub again."
	handle := func(route string, serve func(http.ResponseWriter, *http.Request) error) {
		mux.HandleFunc(route, func(w http.ResponseWriter, r *http.Request) {
			for name, value := range map[string]string{"Cache-Control": "no-store", "Referrer-Policy": "no-referrer", "X-Frame-Options": "DENY",
				"Content-Security-Policy": "default-src 'none'; style-src 'unsafe-inline'; form-action 'self'; frame-ancestors 'none'; base-uri 'none'"} {
				w.Header().Set(name, value)
			}
			ctx, cancel := context.WithTimeout(r.Context(), githubTimeout)
			defer cancel()
			r.Body = http.MaxBytesReader(w, r.Body, 4096)
			err := serve(w, r.WithContext(ctx))
			var problem *apiError
			if errors.Is(err, pgx.ErrNoRows) {
				problem = &apiError{400, expired}
			} else if err != nil && !errors.As(err, &problem) {
				g.logger.Error("github connection failed", "step", r.URL.Path)
				problem = &apiError{500, "Something went wrong. Go back to Foglio and try again."}
			}
			if problem != nil {
				showPage(w, problem.status, browserPage{Title: "GitHub isn’t connected", Text: problem.Message})
			}
		})
	}
	handle("GET /v1/github/setup", g.setup)
	handle("GET /v1/github/callback", g.callback)
	handle("POST /v1/github/confirm", g.confirm)
}

// setup runs after someone picks repositories. The installation ID in the link can be
// made up, so GitHub is asked who this person is before it is used.
func (g *GitHub) setup(w http.ResponseWriter, r *http.Request) error {
	in := r.URL.Query()
	if in.Get("setup_action") == "request" {
		showPage(w, 200, browserPage{Title: "Waiting for approval", Text: "An owner of the GitHub organization has to approve Foglio. After that, choose Connect GitHub in Foglio again."})
		return nil
	}
	state := in.Get("state")
	if state == "" {
		showPage(w, 200, browserPage{Title: "Saved on GitHub", Text: "You can close this page and go back to Foglio."})
		return nil
	}
	id, err := strconv.ParseInt(in.Get("installation_id"), 10, 64)
	if err != nil || id <= 0 {
		return badInput
	}
	verifier, err := db.New(g.pool).SetConnectionInstallation(r.Context(), db.SetConnectionInstallationParams{StateHash: tokenHash(state), InstallationID: pgtype.Int8{Int64: id, Valid: true}})
	if err != nil {
		return err
	}
	http.Redirect(w, r, g.app.AuthorizeURL(state, verifier), http.StatusSeeOther)
	return nil
}

func (g *GitHub) callback(w http.ResponseWriter, r *http.Request) error {
	in, ctx, q := r.URL.Query(), r.Context(), db.New(g.pool)
	hash := tokenHash(in.Get("state"))
	attempt, err := q.FindConnection(ctx, hash)
	if err != nil {
		return err
	}
	if in.Get("code") == "" {
		return &apiError{400, "Foglio needs your approval on GitHub. Go back to Foglio to try again."}
	}
	token, err := g.app.UserToken(ctx, in.Get("code"), attempt.Verifier)
	if err != nil {
		return g.unreachable(err)
	}
	if attempt.InstallationID == 0 {
		return g.choose(w, r, token, attempt.OrgID)
	}
	found, err := g.app.Installation(ctx, attempt.InstallationID)
	if err != nil && !errors.Is(err, githubapp.ErrNotFound) {
		return g.unreachable(err)
	}
	if found.Suspended || len(found.Repositories) == 0 {
		return nothingShared
	}
	allowed, err := g.app.OwnsAccount(ctx, token, found)
	if errors.Is(err, githubapp.ErrRefused) {
		g.logger.Warn("github owner check refused", "installation", found.ID)
		return &apiError{403, "GitHub didn’t let Foglio check whether you own this account. If it uses single sign-on, sign in to it on GitHub first. Otherwise, the Foglio app needs permission to read organization members."}
	}
	if err != nil {
		return g.unreachable(err)
	}
	if !allowed {
		return &apiError{403, "Only an owner of this GitHub account can connect it. Ask one of them to connect it to Foglio."}
	}
	confirm, confirmHash := secretToken()
	name, err := q.AwaitConfirmation(ctx, db.AwaitConfirmationParams{ConfirmHash: confirmHash, StateHash: hash, InstallationID: found.ID})
	if err != nil {
		return err
	}
	repositories := "1 repository"
	if n := len(found.Repositories); n > 1 {
		repositories = strconv.Itoa(n) + " repositories"
	}
	showPage(w, 200, browserPage{Title: "Connect GitHub to " + name + "?", Token: confirm,
		Text: found.Account + " is sharing " + repositories + ". Owners and admins of " + name + " choose which ones each team sees, including any shared later. Foglio can’t change anything on GitHub."})
	return nil
}

// choose offers accounts that already have the app, or goes to GitHub to install it.
// Each choice goes through setup, which checks the person again.
func (g *GitHub) choose(w http.ResponseWriter, r *http.Request, token string, org pgtype.UUID) error {
	list, err := g.app.Installations(r.Context(), token)
	if err != nil {
		return g.unreachable(err)
	}
	connected, err := db.New(g.pool).ListInstallations(r.Context(), org)
	if err != nil {
		return err
	}
	state := r.URL.Query().Get("state")
	var links []pageLink
	for _, i := range list {
		if !slices.ContainsFunc(connected, func(c db.ListInstallationsRow) bool { return c.ID == i.ID }) {
			query := url.Values{"installation_id": {strconv.FormatInt(i.ID, 10)}, "state": {state}}
			links = append(links, pageLink{i.Account, "/v1/github/setup?" + query.Encode()})
		}
	}
	if len(links) == 0 {
		http.Redirect(w, r, g.app.InstallURL(state), http.StatusSeeOther)
		return nil
	}
	showPage(w, 200, browserPage{Title: "Choose a GitHub account", Text: "Foglio is already installed on these accounts.",
		Links: append(links, pageLink{"Use another account", g.app.InstallURL(state)})})
	return nil
}

// unreachable keeps the reason in the log. It never contains a token.
func (g *GitHub) unreachable(err error) error {
	g.logger.Warn("github connection check failed", "error", err)
	if errors.Is(err, githubapp.ErrTooMany) {
		return tooManyShared
	}
	return githubUnreachable
}

// confirm needs a click on a page that names the organization. Without it, sending
// someone an install link would attach their repositories to the sender's organization.
func (g *GitHub) confirm(w http.ResponseWriter, r *http.Request) error {
	if r.ParseForm() != nil {
		return badInput
	}
	ctx, hash := r.Context(), tokenHash(r.PostForm.Get("token"))
	id, err := db.New(g.pool).FindConfirmation(ctx, hash)
	if err != nil {
		return err
	}
	found, err := g.app.Installation(ctx, id)
	if errors.Is(err, githubapp.ErrNotFound) {
		return nothingShared
	}
	if err != nil {
		var problem *apiError
		if err = g.unreachable(err); errors.As(err, &problem) {
			// The token is still unused, so nobody has to start over in Foglio.
			showPage(w, problem.status, browserPage{Title: "GitHub isn’t connected yet", Text: problem.Message, Token: r.PostForm.Get("token"), Button: "Try again"})
			return nil
		}
		return err
	}
	err = pgx.BeginFunc(ctx, g.pool, func(tx pgx.Tx) error {
		q := db.New(tx)
		attempt, err := q.UseConfirmation(ctx, hash)
		if err != nil {
			return err
		}
		if _, err := q.LockOrgOwner(ctx, db.LockOrgOwnerParams{OrgID: attempt.OrgID, UserID: attempt.UserID}); err != nil {
			return orNotFound(err, ownersOnly)
		}
		if err := saveInstallation(ctx, q, found); err != nil {
			return err
		}
		return q.ConnectInstallation(ctx, db.ConnectInstallationParams{OrgID: attempt.OrgID, InstallationID: id, ConnectedBy: attempt.UserID})
	})
	if err != nil {
		return err
	}
	showPage(w, 200, browserPage{Title: "GitHub is connected", Text: "Go back to Foglio to choose which repositories your team sees."})
	return nil
}
