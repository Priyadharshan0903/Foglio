package httpapi

import (
	"context"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"mime"
	"net/http"
	"strings"
	"time"

	"github.com/Priyadharshan0903/Foglio/server/internal/database/db"
	"github.com/Priyadharshan0903/Foglio/server/internal/githubapp"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/logging"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgtype"
	"github.com/jackc/pgx/v5/pgxpool"
)

// Pull request events are usually tens of kilobytes. The limit applies before the
// signature can be checked, so keep it far below GitHub's own 25 MB cap.
const maxWebhookBytes = 2 << 20

type pullRequestEvent struct {
	Action     string `json:"action"`
	Repository struct {
		ID       int64  `json:"id"`
		FullName string `json:"full_name"`
	} `json:"repository"`
	PullRequest githubapp.PullRequest `json:"pull_request"`
	Review      *githubapp.Review     `json:"review"`
}

// RegisterGitHubWebhook accepts deliveries signed with the shared secret. GitHub has
// no Foglio account, so the signature is the only proof of who sent the request.
func RegisterGitHubWebhook(mux *http.ServeMux, pool *pgxpool.Pool, secret string, github *GitHub, logger *slog.Logger) {
	mux.HandleFunc("POST /v1/webhooks/github", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "no-store")
		w.Header().Set("Content-Type", "application/json")
		body, err := io.ReadAll(http.MaxBytesReader(w, r.Body, maxWebhookBytes))
		var tooLarge *http.MaxBytesError
		if errors.As(err, &tooLarge) {
			writeError(r.Context(), w, &apiError{413, "This delivery is too large."}, logger)
			return
		}
		if err != nil {
			writeError(r.Context(), w, badInput, logger)
			return
		}
		if !validSignature(secret, r.Header.Get("X-Hub-Signature-256"), body) {
			writeError(r.Context(), w, &apiError{401, "The webhook signature is missing or invalid."}, logger)
			return
		}
		name := r.Header.Get("X-GitHub-Event")
		if name == "installation" || name == "installation_repositories" {
			github.accessChanged(w, r, body)
			return
		}
		if name != "pull_request" && name != "pull_request_review" {
			w.WriteHeader(http.StatusNoContent)
			return
		}
		if media, _, err := mime.ParseMediaType(r.Header.Get("Content-Type")); err != nil || media != "application/json" {
			writeError(r.Context(), w, &apiError{415, "Set the webhook content type to application/json."}, logger)
			return
		}
		var delivery pgtype.UUID
		var event pullRequestEvent
		if delivery.Scan(r.Header.Get("X-GitHub-Delivery")) != nil || json.Unmarshal(body, &event) != nil || !event.valid(name) {
			writeError(r.Context(), w, badInput, logger)
			return
		}
		ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
		defer cancel()
		if err := saveDelivery(ctx, pool, delivery, name, event); err != nil {
			logger.ErrorContext(ctx, "github delivery failed", "delivery", delivery.String(), "event", name, logging.Cause(err))
			w.WriteHeader(http.StatusInternalServerError)
			json.NewEncoder(w).Encode(&apiError{Message: "Foglio could not save this delivery. Redeliver it from GitHub."})
			return
		}
		w.WriteHeader(http.StatusNoContent)
	})
}

// accessChanged asks GitHub for the current state instead of trusting the event, so
// late or repeated events are harmless.
func (g *GitHub) accessChanged(w http.ResponseWriter, r *http.Request, body []byte) {
	var event struct {
		Installation struct {
			ID int64 `json:"id"`
		} `json:"installation"`
	}
	if json.Unmarshal(body, &event) != nil || event.Installation.ID <= 0 {
		writeError(r.Context(), w, badInput, g.logger)
		return
	}
	if g.app != nil {
		// GitHub stops waiting after ten seconds.
		ctx, cancel := context.WithTimeout(r.Context(), 9*time.Second)
		defer cancel()
		if err := g.changed(ctx, event.Installation.ID); err != nil {
			writeError(r.Context(), w, err, g.logger)
			return
		}
	}
	w.WriteHeader(http.StatusNoContent)
}

func validSignature(secret, header string, body []byte) bool {
	digest, ok := strings.CutPrefix(header, "sha256=")
	got, err := hex.DecodeString(digest)
	if !ok || err != nil {
		return false
	}
	mac := hmac.New(sha256.New, []byte(secret))
	mac.Write(body)
	return hmac.Equal(got, mac.Sum(nil))
}

func (e pullRequestEvent) valid(name string) bool {
	pr := e.PullRequest
	return e.Repository.ID > 0 && e.Repository.FullName != "" && pr.Number > 0 && pr.URL != "" &&
		(pr.State == "open" || pr.State == "closed") && !pr.UpdatedAt.IsZero() &&
		(name != "pull_request_review" || (e.Review != nil && e.Review.ID > 0))
}

// The delivery ID commits together with the change it caused. A failed save leaves no
// ID behind, so redelivering the event from GitHub tries again.
func saveDelivery(ctx context.Context, pool *pgxpool.Pool, delivery pgtype.UUID, name string, e pullRequestEvent) error {
	return pgx.BeginFunc(ctx, pool, func(tx pgx.Tx) error {
		q := db.New(tx)
		added, err := q.RecordGitHubDelivery(ctx, db.RecordGitHubDeliveryParams{ID: delivery, Event: name})
		if err != nil || added == 0 {
			return err
		}
		var reviews []githubapp.Review
		if name == "pull_request_review" && e.decidesReview() {
			reviews = append(reviews, *e.Review)
		}
		return savePullRequest(ctx, q, e.Repository.ID, e.Repository.FullName, e.PullRequest, reviews)
	})
}

// savePullRequest expects only reviews that approve, request changes or were dismissed.
func savePullRequest(ctx context.Context, q *db.Queries, repositoryID int64, repository string, pr githubapp.PullRequest, reviews []githubapp.Review) error {
	if err := q.LockRepository(ctx, repositoryID); err != nil {
		return err
	}
	key := db.GetPullRequestParams{RepositoryID: repositoryID, Number: pr.Number}
	before, err := q.GetPullRequest(ctx, key)
	if err != nil && !errors.Is(err, pgx.ErrNoRows) {
		return err
	}
	merged := pgtype.Timestamptz{}
	if pr.MergedAt != nil {
		merged = pgtype.Timestamptz{Time: *pr.MergedAt, Valid: true}
	}
	if err := q.SavePullRequest(ctx, db.SavePullRequestParams{
		RepositoryID: repositoryID, Number: pr.Number, Repository: repository,
		Title: pr.Title, Url: pr.URL, HeadRef: pr.Head.Ref, State: pr.State, Draft: pr.Draft,
		MergedAt: merged, UpdatedAt: pgtype.Timestamptz{Time: pr.UpdatedAt, Valid: true},
		TicketRefs: ticketRefs(pr.Title, pr.Body, pr.Head.Ref),
	}); err != nil {
		return err
	}
	for _, r := range reviews {
		if err := q.SaveReview(ctx, db.SaveReviewParams{
			ID: r.ID, RepositoryID: repositoryID, Number: pr.Number, ReviewerID: r.User.ID,
			State: r.State, SubmittedAt: pgtype.Timestamptz{Time: r.SubmittedAt, Valid: true},
		}); err != nil {
			return err
		}
	}
	after, err := q.GetPullRequest(ctx, key)
	if err != nil {
		return err
	}
	return syncPullRequest(ctx, q, repositoryID, pr.Number, before != after)
}

// Comments and edits leave a reviewer's earlier decision in place. GitHub sends no
// user when the reviewer's account was deleted.
func (e pullRequestEvent) decidesReview() bool {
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
