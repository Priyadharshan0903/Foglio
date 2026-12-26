package github

import (
	"context"
	"errors"
	"slices"
	"strings"
	"time"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database/db"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/githubapp"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/logging"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgtype"
)

var errOtherRepository = logging.Safe("this name now belongs to another repository")

const (
	catchUpEvery = time.Minute
	// clockSlack covers a difference between this server's clock and GitHub's.
	clockSlack = 5 * time.Minute
	// A person waits for an import, so it asks for fewer review lists.
	importReviews, catchUpReviews = 30, 100
	// A round starts no more checks after this many repositories or review lists. Checking
	// many repositories fully, as after a release, is then spread over several rounds.
	roundRepositories, roundReviews = 20, 100
)

// KeepUp finds changes whose events never arrived, until ctx ends. GitHub does not
// resend events that a stopped or unreachable server missed.
func (s *Service) KeepUp(ctx context.Context) {
	if s.app == nil {
		return
	}
	ticker := time.NewTicker(catchUpEvery)
	defer ticker.Stop()
	for {
		if err := s.CatchUp(ctx); err != nil && ctx.Err() == nil {
			s.logger.WarnContext(ctx, "github catch-up failed", logging.Cause(err))
		}
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
		}
	}
}

// CatchUp checks connected repositories that are due, the longest waiting first. It claims
// one at a time, so those it does not reach are first in the next round.
func (s *Service) CatchUp(ctx context.Context) error {
	for repositories, reviews := 0, 0; repositories < roundRepositories && reviews < roundReviews; repositories++ {
		r, err := database.New(s.pool).ClaimRepositoryToCheck(ctx)
		if errors.Is(err, pgx.ErrNoRows) {
			return nil
		}
		if err != nil {
			return logging.While("find a repository to check", err)
		}
		asked, err := s.catchUp(ctx, r)
		if err != nil && ctx.Err() == nil {
			s.logger.WarnContext(ctx, "github repository check failed", "repository", r.RepositoryID, logging.Cause(err))
		}
		reviews += asked
	}
	return nil
}

// catchUp returns how many review lists it asked GitHub for.
func (s *Service) catchUp(ctx context.Context, r db.ClaimRepositoryToCheckRow) (int, error) {
	ctx, cancel := context.WithTimeout(ctx, time.Minute)
	defer cancel()
	started, since := time.Now(), time.Time{}
	if r.PullsCheckedAt.Valid {
		since = r.PullsCheckedAt.Time.Add(-clockSlack)
	}
	asked, err := s.importPullRequests(ctx, r.InstallationID, r.RepositoryID, r.Name, r.TicketKeys, r.ManualNumbers, since, catchUpReviews)
	if errors.Is(err, githubapp.ErrNotFound) || errors.Is(err, errOtherRepository) {
		// Foglio may have lost access, or missed a new name.
		return asked, s.AccessChanged(ctx, r.InstallationID)
	}
	if err != nil {
		return asked, err
	}
	return asked, database.New(s.pool).FinishRepositoryCheck(ctx, db.FinishRepositoryCheckParams{InstallationID: r.InstallationID, RepositoryID: r.RepositoryID,
		CheckedAt: pgtype.Timestamptz{Time: started, Valid: true}, Previous: r.PullsCheckedAt})
}

// importPullRequests saves pull requests that changed after since, and returns how many
// review lists it asked for. An older answer never replaces a newer event, so running it
// again is harmless. If some reviews cannot be read, the rest is saved and the error
// returned. The saved name can be old and belong to another repository by now, so each
// answer's ID is checked.
func (s *Service) importPullRequests(ctx context.Context, installation, id int64, name string, ticketKeys []string, manual []int64, since time.Time, reviewed int) (asked int, err error) {
	list, reviews, err := s.app.RecentPullRequests(ctx, installation, name, reviewed, func(pr githubapp.PullRequest) bool {
		wanted := !pr.UpdatedAt.Before(since) && (slices.Contains(manual, pr.Number) || slices.ContainsFunc(ticketRefs(pr.Title, pr.Body, pr.Head.Ref), func(ref string) bool {
			key, _, _ := strings.Cut(ref, "-")
			return slices.Contains(ticketKeys, key)
		}))
		if wanted {
			asked++
		}
		return wanted
	})
	for _, pr := range list {
		if pr.Base.Repo.ID != id {
			return asked, errOtherRepository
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
		if err := database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
			return savePullRequest(ctx, q, id, pr.Base.Repo.Name, pr, decisions)
		}); err != nil {
			return asked, logging.While("save a pull request", err)
		}
	}
	return asked, err
}
