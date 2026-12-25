package httpapi

import (
	"net/http"
	"time"

	"github.com/Priyadharshan0903/Foglio/server/internal/database/db"
	"github.com/jackc/pgx/v5/pgtype"
)

type member struct {
	UserID        pgtype.UUID `json:"userId"`
	Role          string      `json:"role"`
	JoinedAt      time.Time   `json:"joinedAt"`
	IsCurrentUser bool        `json:"isCurrentUser"`
	Name          string      `json:"name,omitempty"`
	Email         string      `json:"email,omitempty"`
}

func listMembers(r *http.Request, q *db.Queries, actor pgtype.UUID) (any, error) {
	var org pgtype.UUID
	if org.Scan(r.PathValue("org")) != nil {
		return nil, badInput
	}
	rows, err := q.ListOrgMembers(r.Context(), db.ListOrgMembersParams{OrgID: org, ActorID: actor})
	if err != nil {
		return nil, err
	}
	if len(rows) == 0 {
		return nil, forbidden
	}
	members := make([]member, 0, len(rows))
	for _, row := range rows {
		members = append(members, member{row.UserID, row.Role, row.JoinedAt.Time, row.IsCurrentUser, row.Name.String, row.Email.String})
	}
	return map[string][]member{"members": members}, nil
}

// Lock both memberships in UUID order and check the locked roles before writing.
func editMember(r *http.Request, q *db.Queries, actor pgtype.UUID) (any, error) {
	var org, target pgtype.UUID
	if org.Scan(r.PathValue("org")) != nil || target.Scan(r.PathValue("user")) != nil {
		return nil, badInput
	}
	var input struct {
		Role string `json:"role"`
	}
	if r.Method == http.MethodPatch {
		if !read(r, &input) || (input.Role != "member" && input.Role != "admin") {
			return nil, badInput
		}
	} else if r.ContentLength != 0 {
		return nil, badInput
	}
	if actor == target {
		return nil, forbidden
	}
	ctx := r.Context()
	rows, err := q.LockOrgMembers(ctx, db.LockOrgMembersParams{OrgID: org, ActorID: actor, TargetID: target})
	if err != nil {
		return nil, err
	}
	var caller, previous string
	for _, row := range rows {
		if row.UserID == actor {
			caller = row.Role
		} else if row.UserID == target {
			previous = row.Role
		}
	}
	if caller != "owner" && caller != "admin" {
		return nil, forbidden
	}
	if previous == "" {
		return nil, &apiError{404, "This person is not a member of this organization."}
	}
	if previous == "owner" || (caller == "admin" && previous == "admin") {
		return nil, forbidden
	}
	if previous == input.Role {
		return nil, nil
	}
	var changed int64
	if r.Method == http.MethodDelete {
		changed, err = q.RemoveOrgMember(ctx, db.RemoveOrgMemberParams{OrgID: org, ActorID: actor, TargetID: target})
	} else {
		changed, err = q.ChangeOrgRole(ctx, db.ChangeOrgRoleParams{OrgID: org, ActorID: actor, TargetID: target, PreviousRole: previous, NewRole: input.Role})
	}
	if err != nil {
		return nil, err
	}
	if changed != 1 {
		return nil, &apiError{409, "Membership changed. Refresh and try again."}
	}
	return nil, nil
}
