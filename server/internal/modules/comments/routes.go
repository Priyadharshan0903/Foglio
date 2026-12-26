package comments

import "github.com/Priyadharshan0903/Foglio/server/internal/platform/httpapi"

// Register adds the comment routes.
func Register(router *httpapi.Router, service *Service) {
	h := handler{service}
	router.Handle("GET /v1/teams/{team}/tasks/{task}/comments", httpapi.SmallBody, h.list)
	router.Handle("POST /v1/teams/{team}/tasks/{task}/comments", httpapi.ContentBody, h.create)
	router.Handle("PATCH /v1/teams/{team}/comments/{comment}", httpapi.ContentBody, h.update)
	router.Handle("DELETE /v1/teams/{team}/comments/{comment}", httpapi.SmallBody, h.delete)
}
