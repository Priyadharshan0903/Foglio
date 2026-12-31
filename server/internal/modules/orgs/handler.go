package orgs

import (
	"net/http"
	"strings"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/httpapi"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/signin"
	"github.com/jackc/pgx/v5/pgtype"
)

type handler struct{ service *Service }

type createInput struct {
	OrganizationName string `json:"organizationName"`
	TeamName         string `json:"teamName"`
	TicketKey        string `json:"ticketKey"`
}

// renameInput has no ticket key, so a request that sends one is refused.
type renameInput struct {
	Name string `json:"name"`
}

func (h handler) profile(r *http.Request, user pgtype.UUID) (any, error) {
	return h.service.Profile(r.Context(), user)
}

func (h handler) list(r *http.Request, person signin.Person) (any, error) {
	return h.service.List(r.Context(), person)
}

func (h handler) createOrganization(r *http.Request, person signin.Person) (any, error) {
	var input createInput
	if !httpapi.Read(r, &input) {
		return nil, httpapi.BadInput
	}
	return h.service.CreateOrganization(r.Context(), person, input.OrganizationName, NewTeam{input.TeamName, input.TicketKey})
}

func (h handler) createTeam(r *http.Request, user pgtype.UUID) (any, error) {
	var org pgtype.UUID
	var input createInput
	if org.Scan(r.PathValue("org")) != nil || !httpapi.Read(r, &input) || strings.TrimSpace(input.OrganizationName) != "" {
		return nil, httpapi.BadInput
	}
	return h.service.CreateTeam(r.Context(), user, org, NewTeam{input.TeamName, input.TicketKey})
}

func (h handler) renameOrganization(r *http.Request, user pgtype.UUID) (any, error) {
	var org pgtype.UUID
	var input renameInput
	if org.Scan(r.PathValue("org")) != nil || !httpapi.Read(r, &input) {
		return nil, httpapi.BadInput
	}
	return h.service.RenameOrganization(r.Context(), org, user, input.Name)
}

func (h handler) renameTeam(r *http.Request, user pgtype.UUID) (any, error) {
	var team pgtype.UUID
	var input renameInput
	if team.Scan(r.PathValue("team")) != nil || !httpapi.Read(r, &input) {
		return nil, httpapi.BadInput
	}
	return h.service.RenameTeam(r.Context(), team, user, input.Name)
}

func (h handler) members(r *http.Request, user pgtype.UUID) (any, error) {
	var org pgtype.UUID
	if org.Scan(r.PathValue("org")) != nil {
		return nil, httpapi.BadInput
	}
	members, err := h.service.Members(r.Context(), org, user)
	return map[string][]Member{"members": members}, err
}

func (h handler) teamMembers(r *http.Request, user pgtype.UUID) (any, error) {
	var team pgtype.UUID
	if team.Scan(r.PathValue("team")) != nil {
		return nil, httpapi.BadInput
	}
	members, err := h.service.TeamMembers(r.Context(), team, user)
	return map[string][]Member{"members": members}, err
}

func (h handler) changeRole(r *http.Request, user pgtype.UUID) (any, error) {
	var org, target pgtype.UUID
	var input struct {
		Role string `json:"role"`
	}
	if org.Scan(r.PathValue("org")) != nil || target.Scan(r.PathValue("user")) != nil || !httpapi.Read(r, &input) {
		return nil, httpapi.BadInput
	}
	return nil, h.service.ChangeRole(r.Context(), org, user, target, input.Role)
}

func (h handler) removeMember(r *http.Request, user pgtype.UUID) (any, error) {
	var org, target pgtype.UUID
	if org.Scan(r.PathValue("org")) != nil || target.Scan(r.PathValue("user")) != nil || r.ContentLength != 0 {
		return nil, httpapi.BadInput
	}
	return nil, h.service.RemoveMember(r.Context(), org, user, target)
}

func (h handler) leaveOrganization(r *http.Request, user pgtype.UUID) (any, error) {
	var org pgtype.UUID
	if org.Scan(r.PathValue("org")) != nil || r.ContentLength != 0 {
		return nil, httpapi.BadInput
	}
	return h.service.LeaveOrganization(r.Context(), org, user)
}

func (h handler) leaveTeam(r *http.Request, user pgtype.UUID) (any, error) {
	var team pgtype.UUID
	if team.Scan(r.PathValue("team")) != nil || r.ContentLength != 0 {
		return nil, httpapi.BadInput
	}
	return h.service.LeaveTeam(r.Context(), team, user)
}

func (h handler) addTeamMember(r *http.Request, user pgtype.UUID) (any, error) {
	var team, target pgtype.UUID
	if team.Scan(r.PathValue("team")) != nil || target.Scan(r.PathValue("user")) != nil || r.ContentLength != 0 {
		return nil, httpapi.BadInput
	}
	return nil, h.service.AddTeamMember(r.Context(), team, user, target)
}

func (h handler) removeTeamMember(r *http.Request, user pgtype.UUID) (any, error) {
	var team, target pgtype.UUID
	if team.Scan(r.PathValue("team")) != nil || target.Scan(r.PathValue("user")) != nil || r.ContentLength != 0 {
		return nil, httpapi.BadInput
	}
	return nil, h.service.RemoveTeamMember(r.Context(), team, user, target)
}

func (h handler) invite(r *http.Request, user pgtype.UUID) (any, error) {
	var team pgtype.UUID
	if team.Scan(r.PathValue("team")) != nil {
		return nil, httpapi.BadInput
	}
	code, err := h.service.Invite(r.Context(), team, user)
	return map[string]string{"code": code}, err
}

func (h handler) accept(r *http.Request, person signin.Person) (any, error) {
	var input struct {
		Code string `json:"code"`
	}
	if !httpapi.Read(r, &input) {
		return nil, httpapi.BadInput
	}
	return h.service.Accept(r.Context(), person, input.Code)
}
