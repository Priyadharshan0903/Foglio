package orgs

import (
	"context"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/changefeed"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database/db"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/httpapi"
	"github.com/jackc/pgx/v5/pgtype"
)

var (
	errNotMember     = httpapi.NewError(404, "This person is not a member of this organization.")
	errMemberChanged = httpapi.NewError(409, "Membership changed. Refresh and try again.")
)

// Members is refused to anyone outside the organization, who would see an empty list.
func (s *Service) Members(ctx context.Context, org, user pgtype.UUID) (members []Member, err error) {
	err = database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		rows, err := q.ListOrgMembers(ctx, db.ListOrgMembersParams{OrgID: org, ActorID: user})
		if err != nil {
			return err
		}
		if len(rows) == 0 {
			return httpapi.Forbidden
		}
		for _, row := range rows {
			members = append(members, Member{row.UserID, row.Role, row.JoinedAt.Time, row.IsCurrentUser, row.Name.String, row.Email.String})
		}
		return nil
	})
	return members, err
}

// TeamMembers is what an assignee is picked from. It is refused to anyone outside the team,
// who would see an empty list.
func (s *Service) TeamMembers(ctx context.Context, team, user pgtype.UUID) (members []Member, err error) {
	err = database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		rows, err := q.ListTeamMembers(ctx, db.ListTeamMembersParams{TeamID: team, UserID: user})
		if err != nil {
			return err
		}
		if len(rows) == 0 {
			return changefeed.ErrNoTeamAccess
		}
		for _, row := range rows {
			members = append(members, Member{row.UserID, row.Role, row.JoinedAt.Time, row.IsCurrentUser, row.Name.String, row.Email.String})
		}
		return nil
	})
	return members, err
}

// ChangeRole makes someone an admin or a member. An organization keeps its owner.
func (s *Service) ChangeRole(ctx context.Context, org, user, target pgtype.UUID, role string) error {
	if role != "member" && role != "admin" {
		return httpapi.BadInput
	}
	return s.editMember(ctx, org, user, target, func(ctx context.Context, q *db.Queries, previous string) (int64, error) {
		if previous == role {
			return 1, nil
		}
		return q.ChangeOrgRole(ctx, db.ChangeOrgRoleParams{OrgID: org, ActorID: user, TargetID: target, PreviousRole: previous, NewRole: role})
	})
}

func (s *Service) RemoveMember(ctx context.Context, org, user, target pgtype.UUID) error {
	return s.editMember(ctx, org, user, target, func(ctx context.Context, q *db.Queries, _ string) (int64, error) {
		return q.RemoveOrgMember(ctx, db.RemoveOrgMemberParams{OrgID: org, ActorID: user, TargetID: target})
	})
}

// editMember locks both memberships in UUID order and checks the locked roles before edit
// runs. Owners can edit anyone else, and admins only members.
func (s *Service) editMember(ctx context.Context, org, user, target pgtype.UUID, edit func(ctx context.Context, q *db.Queries, previous string) (int64, error)) error {
	if user == target {
		return httpapi.Forbidden
	}
	return database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		rows, err := q.LockOrgMembers(ctx, db.LockOrgMembersParams{OrgID: org, ActorID: user, TargetID: target})
		if err != nil {
			return err
		}
		roles := map[pgtype.UUID]string{}
		for _, row := range rows {
			roles[row.UserID] = row.Role
		}
		caller, previous := roles[user], roles[target]
		if caller != "owner" && caller != "admin" {
			return httpapi.Forbidden
		}
		if previous == "" {
			return errNotMember
		}
		if previous == "owner" || (caller == "admin" && previous == "admin") {
			return httpapi.Forbidden
		}
		changed, err := edit(ctx, q, previous)
		if err == nil && changed != 1 {
			return errMemberChanged
		}
		return err
	})
}
