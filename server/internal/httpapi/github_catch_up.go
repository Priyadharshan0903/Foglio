package httpapi

import (
	"context"
	"errors"
	"slices"
	"strings"
	"time"

	"github.com/Priyadharshan0903/Foglio/server/internal/database/db"
	"github.com/Priyadharshan0903/Foglio/server/internal/githubapp"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgtype"
)

const (
	catchUpEvery = time.Minute
	// clockSlack covers a difference between this server's clock and GitHub's.
	clockSlack = 5 * time.Minute
	// A person waits for an import, so it asks for fewer review lists.
	importReviews, catchUpReviews = 30, 100
)

// KeepUp finds changes whose events never arrived, until ctx ends. GitHub does not
// resend events that a stopped or unreachable server missed.
func (g *GitHub) KeepUp(ctx context.Context) {
	if g.app == nil {
		return
	}
	ticker := time.NewTicker(catchUpEvery)
	defer ticker.Stop()
	for {
		if err := g.CatchUp(ctx); err != nil && ctx.Err() == nil {
			g.logger.Warn("github catch-up failed", "error", err)
		}
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
		}
	}
}

// CatchUp checks connected repositories that are due. The limit on each round keeps
// Foglio far below GitHub's hourly request limit.
func (g *GitHub) CatchUp(ctx context.Context) error {
	due, err := db.New(g.pool).ClaimRepositoriesToCheck(ctx)
	if err != nil {
		return errors.New("could not list repositories")
	}
	for _, r := range due {
		if err := g.catchUp(ctx, r); err != nil && ctx.Err() == nil {
			g.logger.Warn("github repository check failed", "repository", r.RepositoryID, "error", err)
		}
	}
	return nil
}

func (g *GitHub) catchUp(ctx context.Context, r db.ClaimRepositoriesToCheckRow) error {
	ctx, cancel := context.WithTimeout(ctx, time.Minute)
	defer cancel()
	started, since := time.Now(), time.Time{}
	if r.PullsCheckedAt.Valid {
		since = r.PullsCheckedAt.Time.Add(-clockSlack)
	}
	err := g.importPullRequests(ctx, r.InstallationID, r.RepositoryID, r.Name, r.TicketKeys, since, catchUpReviews)
	if errors.Is(err, githubapp.ErrNotFound) {
		// Foglio may have lost access without hearing about it.
		return g.changed(ctx, r.InstallationID)
	}
	if err != nil {
		return err
	}
	return db.New(g.pool).FinishRepositoryCheck(ctx, db.FinishRepositoryCheckParams{InstallationID: r.InstallationID, RepositoryID: r.RepositoryID,
		CheckedAt: pgtype.Timestamptz{Time: started, Valid: true}, Previous: r.PullsCheckedAt})
}

// importPullRequests saves pull requests that changed after since. An older answer
// never replaces a newer event, so running it again is harmless. The saved name can be old
// and belong to another repository by now, so each answer's ID is checked.
func (g *GitHub) importPullRequests(ctx context.Context, installation, id int64, name string, ticketKeys []string, since time.Time, reviewed int) error {
	list, reviews, err := g.app.RecentPullRequests(ctx, installation, name, reviewed, func(pr githubapp.PullRequest) bool {
		return !pr.UpdatedAt.Before(since) && slices.ContainsFunc(ticketRefs(pr.Title, pr.Body, pr.Head.Ref), func(ref string) bool {
			key, _, _ := strings.Cut(ref, "-")
			return slices.Contains(ticketKeys, key)
		})
	})
	if err != nil {
		return err
	}
	for _, pr := range list {
		if pr.Base.Repo.ID != id {
			return errOtherRepository
		}
		if pr.UpdatedAt.Before(since) {
			continue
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
