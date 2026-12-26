// Package github connects organizations to GitHub accounts, and shows pull requests on the
// tasks they mention.
package github

import (
	"context"
	"errors"
	"log/slog"
	"time"

	"github.com/Priyadharshan0903/Foglio/server/internal/modules/tasks"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database/db"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/githubapp"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/httpapi"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/logging"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgtype"
	"github.com/jackc/pgx/v5/pgxpool"
)

// timeout is for work that a person waits for while Foglio asks GitHub.
const timeout = 12 * time.Second

var (
	errOff           = httpapi.NewError(404, "GitHub isn’t set up on this Foglio server.")
	errUnreachable   = httpapi.NewError(502, "Foglio couldn’t reach GitHub. Try again.")
	errOwnersOnly    = httpapi.NewError(403, "Only an organization owner can connect or disconnect GitHub.")
	errNotShared     = httpapi.NewError(404, "This repository isn’t shared with Foglio on GitHub.")
	errNothingShared = httpapi.NewError(400, "This GitHub account isn’t sharing any repositories with Foglio.")
	errTooMany       = httpapi.NewError(400, "Foglio supports up to 1,000 repositories for each GitHub account. Choose fewer on GitHub.")
)

// Service has a nil app on a server with no GitHub App. Webhooks for pull requests and
// links by hand still work there.
type Service struct {
	pool   *pgxpool.Pool
	app    *githubapp.Client
	tasks  *tasks.Service
	logger *slog.Logger
}

func NewService(pool *pgxpool.Pool, app *githubapp.Client, taskService *tasks.Service, logger *slog.Logger) *Service {
	return &Service{pool, app, taskService, logger}
}

// unreachable keeps the reason in the log. It never contains a token.
func (s *Service) unreachable(ctx context.Context, err error) error {
	s.logger.WarnContext(ctx, "github connection check failed", logging.Cause(err))
	if errors.Is(err, githubapp.ErrTooMany) {
		return errTooMany
	}
	return errUnreachable
}

func orgRole(ctx context.Context, q *db.Queries, org, user pgtype.UUID) (string, error) {
	role, err := q.OrgRole(ctx, db.OrgRoleParams{OrgID: org, UserID: user})
	return role, ifMissing(err, httpapi.Forbidden)
}

func requireManager(ctx context.Context, q *db.Queries, team, user pgtype.UUID) error {
	manager, err := q.IsTeamManager(ctx, db.IsTeamManagerParams{TeamID: team, UserID: user})
	if err == nil && !manager {
		return httpapi.Forbidden
	}
	return err
}

// ifMissing answers with problem when the query found no row.
func ifMissing(err error, problem *httpapi.Error) error {
	if errors.Is(err, pgx.ErrNoRows) {
		return problem
	}
	return err
}
