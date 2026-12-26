package github

import "github.com/Priyadharshan0903/Foglio/server/internal/platform/githubapp"

// Overview is what an organization has connected. It is not available on a server without
// a GitHub App.
type Overview struct {
	Accounts  []Account `json:"accounts"`
	Available bool      `json:"available"`
}

type Account struct {
	ID           int64              `json:"id"`
	Name         string             `json:"name"`
	Suspended    bool               `json:"suspended"`
	SettingsURL  string             `json:"settingsUrl"`
	Repositories []SharedRepository `json:"repositories"`
}

type SharedRepository struct {
	ID      int64  `json:"id"`
	Name    string `json:"name"`
	Private bool   `json:"private"`
}

// Repository is one that a team follows.
type Repository struct {
	ID   int64  `json:"id"`
	Name string `json:"name"`
}

// Approval is what the browser shows after someone approved Foglio on GitHub: a page to
// confirm one account, or the accounts to choose from.
type Approval struct {
	Confirm    *Confirmation
	Accounts   []githubapp.Installation
	InstallURL string
}

type Confirmation struct {
	Token, Account, Organization string
	Repositories                 int
}

// Event is a pull request delivery. Only what Foglio uses is read.
type Event struct {
	Action     string `json:"action"`
	Repository struct {
		ID       int64  `json:"id"`
		FullName string `json:"full_name"`
	} `json:"repository"`
	PullRequest githubapp.PullRequest `json:"pull_request"`
	Review      *githubapp.Review     `json:"review"`
}

func (e Event) valid(name string) bool {
	pr := e.PullRequest
	return e.Repository.ID > 0 && e.Repository.FullName != "" && pr.Number > 0 && pr.URL != "" &&
		(pr.State == "open" || pr.State == "closed") && !pr.UpdatedAt.IsZero() &&
		(name != reviewEvent || (e.Review != nil && e.Review.ID > 0))
}

// decidesReview leaves out comments and edits, which keep a reviewer's earlier decision in
// place. GitHub sends no user when the reviewer's account was deleted.
func (e Event) decidesReview() bool {
	if e.Review.User == nil || e.Review.SubmittedAt.IsZero() {
		return false
	}
	switch e.Action {
	case "submitted":
		return e.Review.State == "approved" || e.Review.State == "changes_requested"
	case "dismissed":
		return e.Review.State == "dismissed"
	}
	return false
}
