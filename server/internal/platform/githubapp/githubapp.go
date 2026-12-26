// Package githubapp talks to GitHub as the Foglio GitHub App. It only reads.
package githubapp

import (
	"bytes"
	"context"
	"crypto"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strings"
	"time"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/logging"
)

const (
	pageSize        = 100
	maxRepositories = 1000
	maxResponse     = 8 << 20
)

var (
	// ErrNotFound means the installation is gone, or this person cannot see it.
	ErrNotFound = logging.Safe("not found on GitHub")
	ErrRefused  = logging.Safe("GitHub returned status 403")
	ErrTooMany  = logging.Safe("too many repositories")
)

type Config struct {
	Slug, ClientID, ClientSecret, PrivateKey string
	// PublicURL is where a browser reaches this server.
	PublicURL string
	// WebURL and APIURL are github.com unless a test replaces them.
	WebURL, APIURL string
}

type Client struct {
	config Config
	key    *rsa.PrivateKey
	http   *http.Client
}

type Repository struct {
	ID      int64  `json:"id"`
	Name    string `json:"full_name"`
	Private bool   `json:"private"`
}

// PullRequest has the same shape in GitHub's API and in its events.
type PullRequest struct {
	Number    int64      `json:"number"`
	Title     string     `json:"title"`
	Body      string     `json:"body"`
	URL       string     `json:"html_url"`
	State     string     `json:"state"`
	Draft     bool       `json:"draft"`
	MergedAt  *time.Time `json:"merged_at"`
	UpdatedAt time.Time  `json:"updated_at"`
	Head      struct {
		Ref string `json:"ref"`
	} `json:"head"`
	Base struct {
		Repo Repository `json:"repo"`
	} `json:"base"`
}

type Review struct {
	ID          int64     `json:"id"`
	State       string    `json:"state"`
	SubmittedAt time.Time `json:"submitted_at"`
	// User is missing when the reviewer's account was deleted.
	User *struct {
		ID int64 `json:"id"`
	} `json:"user"`
}

type Installation struct {
	ID           int64
	AccountID    int64
	Account      string
	Organization bool
	Suspended    bool
	Repositories []Repository
	// CheckedAt is from before the first request, so an older answer never wins.
	CheckedAt time.Time
}

// New accepts the private key as PEM, or as base64 of the PEM so it fits on one line.
func New(config Config) (*Client, error) {
	if config.Slug == "" || config.ClientID == "" || config.ClientSecret == "" {
		return nil, errors.New("the slug, client ID and client secret are required")
	}
	base, err := url.Parse(config.PublicURL)
	if err != nil || base.Host == "" || (base.Scheme != "https" && base.Hostname() != "127.0.0.1") {
		return nil, errors.New("the public URL must use https, or http on 127.0.0.1")
	}
	config.PublicURL = strings.TrimRight(config.PublicURL, "/")
	raw := []byte(strings.TrimSpace(config.PrivateKey))
	if decoded, err := base64.StdEncoding.DecodeString(string(raw)); err == nil {
		raw = decoded
	}
	block, _ := pem.Decode(raw)
	if block == nil {
		return nil, errors.New("the private key is not valid PEM")
	}
	key, err := x509.ParsePKCS1PrivateKey(block.Bytes)
	if err != nil {
		return nil, errors.New("the private key is not a valid RSA key")
	}
	config.PrivateKey = ""
	if config.WebURL == "" {
		config.WebURL, config.APIURL = "https://github.com", "https://api.github.com"
	}
	return &Client{config: config, key: key, http: &http.Client{Timeout: 5 * time.Second}}, nil
}

// InstallURL is where someone picks the account and repositories.
func (c *Client) InstallURL(state string) string {
	return c.config.WebURL + "/apps/" + url.PathEscape(c.config.Slug) + "/installations/new?" + url.Values{"state": {state}}.Encode()
}

func (c *Client) callback() string { return c.config.PublicURL + "/v1/github/callback" }

// AuthorizeURL asks who is at the browser. The verifier stays on this server.
func (c *Client) AuthorizeURL(state, verifier string) string {
	challenge := sha256.Sum256([]byte(verifier))
	return c.config.WebURL + "/login/oauth/authorize?" + url.Values{
		"client_id": {c.config.ClientID}, "redirect_uri": {c.callback()}, "state": {state},
		"code_challenge": {base64.RawURLEncoding.EncodeToString(challenge[:])}, "code_challenge_method": {"S256"},
	}.Encode()
}

// SettingsURL is where the account's owner changes or removes access.
func (c *Client) SettingsURL(i Installation) string {
	if i.Organization {
		return fmt.Sprintf("%s/organizations/%s/settings/installations/%d", c.config.WebURL, url.PathEscape(i.Account), i.ID)
	}
	return fmt.Sprintf("%s/settings/installations/%d", c.config.WebURL, i.ID)
}

// UserToken returns a token for one check. Foglio never stores it.
func (c *Client) UserToken(ctx context.Context, code, verifier string) (string, error) {
	var out struct {
		Token string `json:"access_token"`
	}
	err := c.send(ctx, "POST", c.config.WebURL+"/login/oauth/access_token", "", map[string]string{
		"client_id": c.config.ClientID, "client_secret": c.config.ClientSecret, "code": code,
		"redirect_uri": c.callback(), "code_verifier": verifier}, &out)
	if err == nil && out.Token == "" {
		err = logging.Safe("GitHub did not accept the code")
	}
	return out.Token, err
}

// Installations lists up to 100 accounts this person can use the app with. Being listed
// does not mean they may share its repositories.
func (c *Client) Installations(ctx context.Context, userToken string) ([]Installation, error) {
	var out struct {
		Installations []struct {
			ID      int64 `json:"id"`
			Account struct {
				Login string `json:"login"`
			} `json:"account"`
		} `json:"installations"`
	}
	err := c.send(ctx, "GET", fmt.Sprintf("%s/user/installations?per_page=%d", c.config.APIURL, pageSize), userToken, nil, &out)
	var list []Installation
	for _, i := range out.Installations {
		list = append(list, Installation{ID: i.ID, Account: i.Account.Login})
	}
	return list, err
}

// OwnsAccount reports whether this person owns the account that has the app, which for an
// organization means being one of its owners. An owner decides what the account shares
// later, so a repository added afterwards needs no new check. GitHub refuses to answer when
// the app cannot read members, or when this person has to pass single sign-on first.
func (c *Client) OwnsAccount(ctx context.Context, userToken string, i Installation) (bool, error) {
	if !i.Organization {
		var person struct {
			ID int64 `json:"id"`
		}
		err := c.send(ctx, "GET", c.config.APIURL+"/user", userToken, nil, &person)
		return err == nil && person.ID != 0 && person.ID == i.AccountID, err
	}
	var membership struct {
		State string `json:"state"`
		Role  string `json:"role"`
	}
	err := c.send(ctx, "GET", c.config.APIURL+"/user/memberships/orgs/"+url.PathEscape(i.Account), userToken, nil, &membership)
	if errors.Is(err, ErrNotFound) {
		return false, nil
	}
	return err == nil && membership.State == "active" && membership.Role == "admin", err
}

// Installation reads the account and every repository it shares now. A suspended
// installation shares none.
func (c *Client) Installation(ctx context.Context, id int64) (Installation, error) {
	found := Installation{ID: id, CheckedAt: time.Now()}
	jwt, err := c.appToken(found.CheckedAt)
	if err != nil {
		return found, err
	}
	path := fmt.Sprintf("%s/app/installations/%d", c.config.APIURL, id)
	var details struct {
		Account struct {
			ID    int64  `json:"id"`
			Login string `json:"login"`
			Type  string `json:"type"`
		} `json:"account"`
		SuspendedAt *time.Time `json:"suspended_at"`
	}
	if err := c.send(ctx, "GET", path, jwt, nil, &details); err != nil {
		return found, err
	}
	found.AccountID, found.Account, found.Organization = details.Account.ID, details.Account.Login, details.Account.Type == "Organization"
	if found.Suspended = details.SuspendedAt != nil; found.Suspended {
		return found, nil
	}
	token, err := c.installationToken(ctx, id, jwt)
	if err != nil {
		return found, err
	}
	found.Repositories, err = c.repositories(ctx, token)
	return found, err
}

func (c *Client) installationToken(ctx context.Context, id int64, jwt string) (string, error) {
	var access struct {
		Token string `json:"token"`
	}
	err := c.send(ctx, "POST", fmt.Sprintf("%s/app/installations/%d/access_tokens", c.config.APIURL, id), jwt, nil, &access)
	return access.Token, err
}

// RecentPullRequests returns the 100 most recently updated pull requests, and the
// reviews of the first ones that wanted chooses. Each review list is another request. If
// some of those fail, it returns an error together with everything it could read.
func (c *Client) RecentPullRequests(ctx context.Context, installation int64, repository string, reviewed int, wanted func(PullRequest) bool) ([]PullRequest, map[int64][]Review, error) {
	jwt, err := c.appToken(time.Now())
	if err != nil {
		return nil, nil, err
	}
	token, err := c.installationToken(ctx, installation, jwt)
	if err != nil {
		return nil, nil, err
	}
	base := c.config.APIURL + "/repos/" + repository + "/pulls"
	var list []PullRequest
	if err := c.send(ctx, "GET", fmt.Sprintf("%s?state=all&sort=updated&direction=desc&per_page=%d", base, pageSize), token, nil, &list); err != nil {
		return nil, nil, err
	}
	type answer struct {
		number  int64
		reviews []Review
		err     error
	}
	answers, slots, asked := make(chan answer), make(chan struct{}, 5), 0
	for _, pr := range list {
		if asked == reviewed || !wanted(pr) {
			continue
		}
		asked++
		go func() {
			slots <- struct{}{}
			defer func() { <-slots }()
			a := answer{number: pr.Number}
			a.err = c.send(ctx, "GET", fmt.Sprintf("%s/%d/reviews?per_page=%d", base, pr.Number, pageSize), token, nil, &a.reviews)
			answers <- a
		}()
	}
	reviews := map[int64][]Review{}
	for range asked {
		a := <-answers
		if a.err != nil {
			err = a.err
			continue
		}
		reviews[a.number] = a.reviews
	}
	return list, reviews, err
}

func (c *Client) repositories(ctx context.Context, token string) ([]Repository, error) {
	var all []Repository
	for page := 1; ; page++ {
		var out struct {
			Total        int          `json:"total_count"`
			Repositories []Repository `json:"repositories"`
		}
		if err := c.send(ctx, "GET", fmt.Sprintf("%s/installation/repositories?per_page=%d&page=%d", c.config.APIURL, pageSize, page), token, nil, &out); err != nil {
			return nil, err
		}
		if out.Total > maxRepositories {
			return nil, ErrTooMany
		}
		all = append(all, out.Repositories...)
		if len(out.Repositories) < pageSize {
			return all, nil
		}
		if page*pageSize >= maxRepositories {
			if len(all) == out.Total {
				return all, nil
			}
			return nil, ErrTooMany
		}
	}
}

// appToken proves this server is the GitHub App. It starts a minute early because
// clocks differ.
func (c *Client) appToken(now time.Time) (string, error) {
	claims, err := json.Marshal(map[string]any{"iat": now.Add(-time.Minute).Unix(), "exp": now.Add(5 * time.Minute).Unix(), "iss": c.config.ClientID})
	if err != nil {
		return "", err
	}
	encode := base64.RawURLEncoding.EncodeToString
	unsigned := encode([]byte(`{"alg":"RS256","typ":"JWT"}`)) + "." + encode(claims)
	digest := sha256.Sum256([]byte(unsigned))
	signature, err := rsa.SignPKCS1v15(rand.Reader, c.key, crypto.SHA256, digest[:])
	return unsigned + "." + encode(signature), err
}

// Errors carry only the status or network problem, because a response or URL can hold a secret.
// A dropped request is sent once more, except the sign-in code, which GitHub accepts only once.
// It is the only request with a body.
func (c *Client) send(ctx context.Context, method, address, token string, body, out any) error {
	var payload []byte
	if body != nil {
		var err error
		if payload, err = json.Marshal(body); err != nil {
			return err
		}
	}
	resp, err := c.request(ctx, method, address, token, payload)
	if err != nil && body == nil && ctx.Err() == nil {
		resp, err = c.request(ctx, method, address, token, payload)
	}
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode == http.StatusNotFound {
		return ErrNotFound
	}
	if resp.StatusCode == http.StatusForbidden {
		return ErrRefused
	}
	if resp.StatusCode < 200 || resp.StatusCode > 299 {
		return logging.Safe(fmt.Sprintf("GitHub returned status %d", resp.StatusCode))
	}
	if json.NewDecoder(io.LimitReader(resp.Body, maxResponse)).Decode(out) != nil {
		return logging.Safe("GitHub returned an unexpected response")
	}
	return nil
}

func (c *Client) request(ctx context.Context, method, address, token string, payload []byte) (*http.Response, error) {
	req, err := http.NewRequestWithContext(ctx, method, address, bytes.NewReader(payload))
	if err != nil {
		return nil, logging.Safe("invalid GitHub request")
	}
	req.Header.Set("Accept", "application/json")
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("User-Agent", "Foglio")
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	resp, err := c.http.Do(req)
	var failed *url.Error
	if errors.As(err, &failed) {
		return nil, logging.While("could not reach GitHub", failed.Err)
	}
	return resp, err
}
