package github

import (
	"context"
	"errors"
	"net/http"
	"net/url"
	"strconv"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/httpapi"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/logging"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/webpage"
)

const notYou = "If you didn’t start this in Foglio, close this page."

type pages struct{ service *Service }

// serve shows a refusal as a page, because a person is looking at it.
func (p pages) serve(page func(http.ResponseWriter, *http.Request) error) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		for name, value := range map[string]string{"Cache-Control": "no-store", "Referrer-Policy": "no-referrer", "X-Frame-Options": "DENY",
			"Content-Security-Policy": "default-src 'none'; style-src 'unsafe-inline'; form-action 'self'; frame-ancestors 'none'; base-uri 'none'"} {
			w.Header().Set(name, value)
		}
		ctx, cancel := context.WithTimeout(r.Context(), timeout)
		defer cancel()
		r.Body = http.MaxBytesReader(w, r.Body, httpapi.SmallBody)
		err := page(w, r.WithContext(ctx))
		if err == nil {
			return
		}
		var problem *httpapi.Error
		if !errors.As(err, &problem) {
			p.service.logger.ErrorContext(ctx, "github connection failed", "step", r.URL.Path, logging.Cause(err))
			problem = httpapi.NewError(500, "Something went wrong. Go back to Foglio and try again.")
		}
		showPage(w, problem.Status, webpage.Page{Kind: webpage.Problem, Title: "GitHub isn’t connected", Text: problem.Message})
	}
}

func showPage(w http.ResponseWriter, status int, page webpage.Page) {
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.WriteHeader(status)
	webpage.Render(w, page)
}

func confirmForm(token, button string) *webpage.Form {
	return &webpage.Form{Action: "/v1/github/confirm", Name: "token", Value: token, Button: button}
}

// setup runs after someone picks repositories, or an account that already has the app.
func (p pages) setup(w http.ResponseWriter, r *http.Request) error {
	in := r.URL.Query()
	if in.Get("setup_action") == "request" {
		showPage(w, 200, webpage.Page{Kind: webpage.Waiting, Title: "Waiting for approval", Text: "An owner of the GitHub organization has to approve Foglio. After that, choose Connect GitHub in Foglio again."})
		return nil
	}
	state := in.Get("state")
	if state == "" {
		showPage(w, 200, webpage.Page{Title: "Saved on GitHub", Text: "You can close this page and go back to Foglio."})
		return nil
	}
	id, err := strconv.ParseInt(in.Get("installation_id"), 10, 64)
	if err != nil || id <= 0 {
		return httpapi.BadInput
	}
	next, err := p.service.ChooseAccount(r.Context(), state, id)
	if err != nil {
		return err
	}
	http.Redirect(w, r, next, http.StatusSeeOther) //nolint:gosec // The address starts with GitHub's, from the server's settings.
	return nil
}

// callback offers accounts that already have the app, or goes to GitHub to install it.
// Each choice goes through setup, which checks the person again.
func (p pages) callback(w http.ResponseWriter, r *http.Request) error {
	state := r.URL.Query().Get("state")
	approval, err := p.service.Approve(r.Context(), state, r.URL.Query().Get("code"))
	if err != nil {
		return err
	}
	if approval.Confirm != nil {
		showPage(w, 200, confirmPage(*approval.Confirm))
		return nil
	}
	if len(approval.Accounts) == 0 {
		http.Redirect(w, r, approval.InstallURL, http.StatusSeeOther)
		return nil
	}
	var links []webpage.Link
	for _, account := range approval.Accounts {
		query := url.Values{"installation_id": {strconv.FormatInt(account.ID, 10)}, "state": {state}}
		links = append(links, webpage.Link{Name: account.Account, URL: "/v1/github/setup?" + query.Encode()})
	}
	showPage(w, 200, webpage.Page{Title: "Choose a GitHub account", Text: "Foglio is already installed on these accounts.",
		Links: append(links, webpage.Link{Name: "Use another account", URL: approval.InstallURL})})
	return nil
}

func confirmPage(c Confirmation) webpage.Page {
	repositories := "1 repository"
	if c.Repositories > 1 {
		repositories = strconv.Itoa(c.Repositories) + " repositories"
	}
	return webpage.Page{Title: "Connect GitHub to " + c.Organization + "?", Text: "Show pull requests and reviews on your team’s tasks.",
		Account: c.Account, Organization: c.Organization, Form: confirmForm(c.Token, "Connect"), Note: notYou,
		Facts: []string{
			c.Account + " is sharing " + repositories + ".",
			"Owners and admins of " + c.Organization + " choose which ones each team sees, including any shared later.",
			"Foglio can’t change anything on GitHub.",
		}}
}

// confirm needs a click on a page that names the organization. Without it, sending
// someone an install link would attach their repositories to the sender's organization.
func (p pages) confirm(w http.ResponseWriter, r *http.Request) error {
	if r.ParseForm() != nil {
		return httpapi.BadInput
	}
	token := r.PostForm.Get("token")
	err := p.service.Confirm(r.Context(), token)
	var problem *httpapi.Error
	if errors.As(err, &problem) && (errors.Is(err, errUnreachable) || errors.Is(err, errTooMany)) {
		// The token is still unused, so nobody has to start over in Foglio.
		showPage(w, problem.Status, webpage.Page{Kind: webpage.Problem, Title: "GitHub isn’t connected yet", Text: problem.Message,
			Form: confirmForm(token, "Try again"), Note: notYou})
		return nil
	}
	if err != nil {
		return err
	}
	showPage(w, 200, webpage.Page{Kind: webpage.Done, Title: "GitHub is connected", Text: "Go back to Foglio to choose which repositories your team sees."})
	return nil
}
