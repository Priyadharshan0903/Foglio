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
	errNotMember     = httpapi.NewError(404, "This person is not a member of this organization.")
	errMemberChanged = httpapi.NewError(409, "Membership changed. Refresh and try again.")
	errOwnerLeaves   = httpapi.NewError(409, "You own this organization. Make someone else the owner before you leave.")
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

// ChangeRole makes someone an admin or a member. Only the owner can make someone the owner.
func (s *Service) ChangeRole(ctx context.Context, org, user, target pgtype.UUID, role string) error {
	if role == "owner" {
		return s.transferOwnership(ctx, org, user, target)
	}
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

// transferOwnership makes the owner an admin and the target the owner, or neither, so an
// organization always has one owner. Both rows are locked first, so of two transfers at the
// same time, the second finds that the caller is no longer the owner.
func (s *Service) transferOwnership(ctx context.Context, org, user, target pgtype.UUID) error {
	return s.editMember(ctx, org, user, target, func(ctx context.Context, q *db.Queries, previous string) (int64, error) {
		stepped, err := q.StepDownAsOwner(ctx, db.StepDownAsOwnerParams{OrgID: org, UserID: user})
		if err != nil {
			return 0, err
		}
		if stepped == 0 {
			return 0, httpapi.Forbidden
		}
		return q.ChangeOrgRole(ctx, db.ChangeOrgRoleParams{OrgID: org, ActorID: user, TargetID: target, PreviousRole: previous, NewRole: "owner"})
	})
}

func (s *Service) RemoveMember(ctx context.Context, org, user, target pgtype.UUID) error {
	return s.editMember(ctx, org, user, target, func(ctx context.Context, q *db.Queries, _ string) (int64, error) {
		return q.RemoveOrgMember(ctx, db.RemoveOrgMemberParams{OrgID: org, ActorID: user, TargetID: target})
	})
}

// LeaveOrganization also takes the person off every team in it. The owner hands the
// organization to someone else first, so it always has one. The query refuses an owner too,
// in case the person became one after their role was read.
func (s *Service) LeaveOrganization(ctx context.Context, org, user pgtype.UUID) (result Memberships, err error) {
	err = database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		role, err := q.OrgRole(ctx, db.OrgRoleParams{OrgID: org, UserID: user})
		if errors.Is(err, pgx.ErrNoRows) {
			return httpapi.Forbidden
		}
		if err != nil {
			return err
		}
		if role == "owner" {
			return errOwnerLeaves
		}
		left, err := q.RemoveOrgMember(ctx, db.RemoveOrgMemberParams{OrgID: org, ActorID: user, TargetID: user})
		if err != nil {
			return err
		}
		if left != 1 {
			return errMemberChanged
		}
		result, err = list(ctx, q, user, nil)
		return err
	})
	return result, err
}

// editMember runs edit once lockMembers has allowed the caller to change the target.
func (s *Service) editMember(ctx context.Context, org, user, target pgtype.UUID, edit func(ctx context.Context, q *db.Queries, previous string) (int64, error)) error {
	if user == target {
		return httpapi.Forbidden
	}
	return database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		previous, err := lockMembers(ctx, q, org, user, target)
		if err != nil {
			return err
		}
		changed, err := edit(ctx, q, previous)
		if err == nil && changed != 1 {
			return errMemberChanged
		}
		return err
	})
}

// lockMembers locks both memberships in UUID order, checks the locked roles and returns the
// target's. Owners can edit anyone else, and admins only members.
func lockMembers(ctx context.Context, q *db.Queries, org, user, target pgtype.UUID) (previous string, err error) {
	rows, err := q.LockOrgMembers(ctx, db.LockOrgMembersParams{OrgID: org, ActorID: user, TargetID: target})
	if err != nil {
		return "", err
	}
	roles := map[pgtype.UUID]string{}
	for _, row := range rows {
		roles[row.UserID] = row.Role
	}
	caller, previous := roles[user], roles[target]
	if caller != "owner" && caller != "admin" {
		return "", httpapi.Forbidden
	}
	if previous == "" {
		return "", errNotMember
	}
	if previous == "owner" || (caller == "admin" && previous == "admin") {
		return "", httpapi.Forbidden
	}
	return previous, nil
}
