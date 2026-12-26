package notes

import "github.com/Priyadharshan0903/Foglio/server/internal/platform/httpapi"

// Register adds the note routes. Reading notes goes through the team's changes.
func Register(router *httpapi.Router, service *Service) {
	h := handler{service}
	router.Handle("POST /v1/teams/{team}/notes", httpapi.ContentBody, h.create)
	router.Handle("PATCH /v1/teams/{team}/notes/{note}", httpapi.ContentBody, h.update)
	router.Handle("DELETE /v1/teams/{team}/notes/{note}", httpapi.SmallBody, h.delete)
}
