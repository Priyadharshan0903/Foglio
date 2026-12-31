package orgs

import "github.com/Priyadharshan0903/Foglio/server/internal/platform/httpapi"

// Register adds the routes for people, organizations, teams, members and invites. The
// three that use HandlePerson also serve someone Foglio has not saved yet.
func Register(router *httpapi.Router, service *Service) {
	h := handler{service}
	router.Handle("GET /v1/me", httpapi.SmallBody, h.profile)
	router.HandlePerson("GET /v1/orgs", httpapi.SmallBody, h.list)
	router.HandlePerson("POST /v1/orgs", httpapi.SmallBody, h.createOrganization)
	router.Handle("PATCH /v1/orgs/{org}", httpapi.SmallBody, h.renameOrganization)
	router.Handle("POST /v1/orgs/{org}/teams", httpapi.SmallBody, h.createTeam)
	router.Handle("PATCH /v1/teams/{team}", httpapi.SmallBody, h.renameTeam)
	router.Handle("GET /v1/orgs/{org}/members", httpapi.SmallBody, h.members)
	router.Handle("PATCH /v1/orgs/{org}/members/{user}", httpapi.SmallBody, h.changeRole)
	router.Handle("DELETE /v1/orgs/{org}/members/{user}", httpapi.SmallBody, h.removeMember)
	router.Handle("DELETE /v1/orgs/{org}/membership", httpapi.SmallBody, h.leaveOrganization)
	router.Handle("GET /v1/teams/{team}/members", httpapi.SmallBody, h.teamMembers)
	router.Handle("PUT /v1/teams/{team}/members/{user}", httpapi.SmallBody, h.addTeamMember)
	router.Handle("DELETE /v1/teams/{team}/members/{user}", httpapi.SmallBody, h.removeTeamMember)
	router.Handle("DELETE /v1/teams/{team}/membership", httpapi.SmallBody, h.leaveTeam)
	router.Handle("POST /v1/teams/{team}/invites", httpapi.SmallBody, h.invite)
	router.HandlePerson("POST /v1/invites/accept", httpapi.SmallBody, h.accept)
}
