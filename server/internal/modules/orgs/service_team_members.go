package orgs

import (
	"context"
	"errors"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/changefeed"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database/db"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/httpapi"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgtype"
)

var (
	errLastOnTeam = httpapi.NewError(409, "You’re the only person on this team. Add someone else before you leave.")
	errNotOnTeam  = httpapi.NewError(404, "This person is not on this team.")
)

// LeaveTeam keeps the person in the organization and on their other teams. It holds the
// team's lock, so two people who leave together cannot both be the last one.
func (s *Service) LeaveTeam(ctx context.Context, team, user pgtype.UUID) (result Memberships, err error) {
	err = database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		if err := lockTeam(ctx, q, team, user); err != nil {
			return err
		}
		left, err := q.RemoveTeamMember(ctx, db.RemoveTeamMemberParams{TeamID: team, UserID: user})
		if err != nil {
			return err
		}
		if left == 0 {
			return errLastOnTeam
		}
		result, err = list(ctx, q, user, nil)
		return err
	})
	return result, err
}

// AddTeamMember puts someone from the organization on a team without an invite code. Like a
// code, it takes an owner or admin who is on the team. Adding someone again changes nothing.
func (s *Service) AddTeamMember(ctx context.Context, team, user, target pgtype.UUID) error {
	return database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		if err := changefeed.RequireManager(ctx, q, team, user); err != nil {
			return err
		}
		org, err := teamOrganization(ctx, q, team)
		if err != nil {
			return err
		}
		_, err = q.JoinTeam(ctx, db.JoinTeamParams{OrgID: org, TeamID: team, UserID: target})
		if database.IsInvalidReference(err) {
			return errNotMember
		}
		return err
	})
}

// RemoveTeamMember takes someone off one team and leaves the rest of their access alone. It
// follows the rule for removing them from the organization. The caller is on the team, so
// the team keeps at least one member.
func (s *Service) RemoveTeamMember(ctx context.Context, team, user, target pgtype.UUID) error {
	if user == target {
		return httpapi.Forbidden
	}
	return database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		org, err := teamOrganization(ctx, q, team)
		if err != nil {
			return err
		}
		if _, err := lockMembers(ctx, q, org, user, target); err != nil {
			return err
		}
		if err := lockTeam(ctx, q, team, user); err != nil {
			return err
		}
		removed, err := q.RemoveTeamMember(ctx, db.RemoveTeamMemberParams{TeamID: team, UserID: target})
		if err == nil && removed == 0 {
			return errNotOnTeam
		}
		return err
	})
}

// lockTeam is refused to anyone who is not on the team. It comes after the locks on
// memberships.
func lockTeam(ctx context.Context, q *db.Queries, team, user pgtype.UUID) error {
	_, err := q.LockTeam(ctx, db.LockTeamParams{TeamID: team, UserID: user})
	if errors.Is(err, pgx.ErrNoRows) {
		return changefeed.ErrNoTeamAccess
	}
	return err
}

func teamOrganization(ctx context.Context, q *db.Queries, team pgtype.UUID) (pgtype.UUID, error) {
	org, err := q.TeamOrganization(ctx, team)
	if errors.Is(err, pgx.ErrNoRows) {
		return org, changefeed.ErrNoTeamAccess
	}
	return org, err
}
