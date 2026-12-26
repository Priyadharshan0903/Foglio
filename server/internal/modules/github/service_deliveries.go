package github

import (
	"context"
	"errors"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database/db"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/githubapp"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgtype"
)

// SaveDelivery commits the delivery ID together with the change it caused. A failed save
// leaves no ID behind, so redelivering the event from GitHub tries again.
func (s *Service) SaveDelivery(ctx context.Context, delivery pgtype.UUID, name string, e Event) error {
	return database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		added, err := q.RecordGitHubDelivery(ctx, db.RecordGitHubDeliveryParams{ID: delivery, Event: name})
		if err != nil || added == 0 {
			return err
		}
		var reviews []githubapp.Review
		if name == reviewEvent && e.decidesReview() {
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
