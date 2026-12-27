package projects

import "github.com/Priyadharshan0903/Foglio/server/internal/platform/httpapi"

// Register adds the project routes. They name a team, because access to a project comes from
// being on one of its teams.
func Register(router *httpapi.Router, service *Service) {
	h := handler{service}
	router.Handle("GET /v1/teams/{team}/projects", httpapi.SmallBody, h.list)
	router.Handle("POST /v1/teams/{team}/projects", httpapi.ContentBody, h.create)
	router.Handle("PATCH /v1/teams/{team}/projects/{project}", httpapi.ContentBody, h.update)
	router.Handle("DELETE /v1/teams/{team}/projects/{project}", httpapi.SmallBody, h.delete)
	router.Handle("PUT /v1/teams/{team}/projects/{project}/teams/{other}", httpapi.SmallBody, h.addTeam)
	router.Handle("DELETE /v1/teams/{team}/projects/{project}/teams/{other}", httpapi.SmallBody, h.removeTeam)
}
