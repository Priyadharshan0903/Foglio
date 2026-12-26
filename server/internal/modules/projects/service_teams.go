package projects

import (
	"context"
	"slices"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/changefeed"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database/db"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/httpapi"
	"github.com/jackc/pgx/v5/pgtype"
)

var (
	errOtherOrganization = httpapi.NewError(400, "Choose a team from the project’s organization.")
	errLastTeam          = httpapi.NewError(409, "This is the project’s only team. Delete the project instead.")
)

// requireBoth allows an owner or admin who is on both teams, because the change shows the
// project to one team or hides it from the other.
func requireBoth(ctx context.Context, w changefeed.Write, other pgtype.UUID) error {
	if err := changefeed.RequireManager(ctx, w.Queries, w.Team, w.Actor); err != nil {
		return err
	}
	return changefeed.RequireManager(ctx, w.Queries, other, w.Actor)
}

func (s *Service) AddTeam(ctx context.Context, op changefeed.Operation, other pgtype.UUID) (project *Project, err error) {
	err = database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		w, replayed, teams, err := begin(ctx, q, op, other)
		if err != nil {
			return err
		}
		if project, err = find(ctx, w); err != nil || replayed {
			return err
		}
		if err := requireBoth(ctx, w, other); err != nil {
			return err
		}
		if slices.Contains(teams, other) {
			return nil
		}
		if err := checkName(ctx, w, *project.Name, []pgtype.UUID{other}); err != nil {
			return err
		}
		added, err := q.AddProjectTeam(ctx, db.AddProjectTeamParams{ID: w.Item, TeamID: other})
		if err != nil {
			return err
		}
		if added == 0 {
			return errOtherOrganization
		}
		if err := q.TouchProject(ctx, w.Item); err != nil {
			return err
		}
		if err := record(ctx, w, append(teams, other)); err != nil {
			return err
		}
		project, err = find(ctx, w)
		return err
	})
	return project, err
}

// RemoveTeam also takes the project off that team's tasks.
func (s *Service) RemoveTeam(ctx context.Context, op changefeed.Operation, other pgtype.UUID) error {
	return database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		w, replayed, teams, err := begin(ctx, q, op)
		if err != nil || replayed {
			return err
		}
		if err := requireBoth(ctx, w, other); err != nil {
			return err
		}
		if !slices.Contains(teams, other) {
			return nil
		}
		if len(teams) == 1 {
			return errLastTeam
		}
		if err := recordTasks(ctx, w, []pgtype.UUID{other}); err != nil {
			return err
		}
		if err := q.RemoveProjectTeam(ctx, db.RemoveProjectTeamParams{ID: w.Item, TeamID: other}); err != nil {
			return err
		}
		if err := q.TouchProject(ctx, w.Item); err != nil {
			return err
		}
		return record(ctx, w, teams)
	})
}
