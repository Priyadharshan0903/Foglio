package github

import (
	"context"
	"time"

	"github.com/Priyadharshan0903/Foglio/server/internal/modules/tasks"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/changefeed"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database/db"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/logging"
	"github.com/jackc/pgx/v5/pgtype"
)

func (s *Service) Repositories(ctx context.Context, team, user pgtype.UUID) (list []Repository, err error) {
	err = database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) (err error) {
		if err := changefeed.RequireMember(ctx, q, team, user); err != nil {
			return err
		}
		list, err = repositories(ctx, q, team)
		return err
	})
	return list, err
}

func repositories(ctx context.Context, q *db.Queries, team pgtype.UUID) ([]Repository, error) {
	rows, err := q.ListTeamRepositories(ctx, team)
	if err != nil {
		return nil, err
	}
	list := make([]Repository, 0, len(rows))
	for _, row := range rows {
		list = append(list, Repository{row.RepositoryID, row.Repository})
	}
	return list, nil
}

// ConnectRepository only accepts what GitHub shares with the team's organization now. Then
// it brings in the pull requests that already exist.
func (s *Service) ConnectRepository(ctx context.Context, team, user pgtype.UUID, id int64) (list []Repository, err error) {
	var shared db.LockSharedRepositoryRow
	var added int64
	err = database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) (err error) {
		if err := changefeed.RequireManager(ctx, q, team, user); err != nil {
			return err
		}
		if shared, err = q.LockSharedRepository(ctx, db.LockSharedRepositoryParams{TeamID: team, RepositoryID: id}); err != nil {
			return ifMissing(err, errNotShared)
		}
		if err := q.LockRepository(ctx, id); err != nil {
			return err
		}
		if _, err := q.LockTeam(ctx, db.LockTeamParams{TeamID: team, UserID: user}); err != nil {
			return ifMissing(err, changefeed.ErrNoTeamAccess)
		}
		added, err = q.ConnectRepository(ctx, db.ConnectRepositoryParams{TeamID: team, RepositoryID: id, ConnectedBy: user})
		if err != nil {
			return err
		}
		if added == 1 {
			affected, err := q.AddAutomaticLinks(ctx, db.AddAutomaticLinksParams{TeamID: team, RepositoryID: pgtype.Int8{Int64: id, Valid: true}})
			if err != nil {
				return err
			}
			if err := tasks.RecordChanges(ctx, q, team, user, affected); err != nil {
				return err
			}
		}
		list, err = repositories(ctx, q, team)
		return err
	})
	if err != nil || s.app == nil {
		return list, err
	}
	ctx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()
	if added == 1 {
		if err := database.New(s.pool).CheckRepositoryFully(ctx, id); err != nil {
			s.logger.WarnContext(ctx, "github full check could not be requested", "repository", id, logging.Cause(err))
		}
	}
	if _, err := s.importPullRequests(ctx, shared.InstallationID, id, shared.Name, []string{shared.TicketKey}, nil, time.Time{}, importReviews); err != nil {
		// The repository is connected either way, and CatchUp tries again.
		s.logger.WarnContext(ctx, "github import failed", "repository", id, logging.Cause(err))
	}
	return list, nil
}

func (s *Service) DisconnectRepository(ctx context.Context, team, user pgtype.UUID, id int64) error {
	return database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		if err := changefeed.RequireManager(ctx, q, team, user); err != nil {
			return err
		}
		if _, err := q.LockTeam(ctx, db.LockTeamParams{TeamID: team, UserID: user}); err != nil {
			return ifMissing(err, changefeed.ErrNoTeamAccess)
		}
		return dropRepository(ctx, q, team, id, user)
	})
}

// dropRepository also removes the repository's pull requests from the team's tasks. The
// caller holds the team's lock.
func dropRepository(ctx context.Context, q *db.Queries, team pgtype.UUID, id int64, actor pgtype.UUID) error {
	affected, err := q.ListLinkedTasks(ctx, db.ListLinkedTasksParams{TeamID: team, RepositoryID: id})
	if err != nil {
		return err
	}
	if err := q.DisconnectRepository(ctx, db.DisconnectRepositoryParams{TeamID: team, RepositoryID: id}); err != nil {
		return err
	}
	return tasks.RecordChanges(ctx, q, team, actor, affected)
}
