package cycles

import "github.com/Priyadharshan0903/Foglio/server/internal/platform/httpapi"

// Register adds the cycle routes. A task joins a cycle through its own cycleId.
func Register(router *httpapi.Router, service *Service) {
	h := handler{service}
	router.Handle("GET /v1/teams/{team}/cycles", httpapi.SmallBody, h.list)
	router.Handle("POST /v1/teams/{team}/cycles", httpapi.SmallBody, h.create)
	router.Handle("PATCH /v1/teams/{team}/cycles/{cycle}", httpapi.SmallBody, h.update)
	router.Handle("DELETE /v1/teams/{team}/cycles/{cycle}", httpapi.SmallBody, h.delete)
}
