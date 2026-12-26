package inbox

import "github.com/Priyadharshan0903/Foglio/server/internal/platform/httpapi"

// Register adds the inbox routes. An inbox belongs to a person and covers all of their teams.
func Register(router *httpapi.Router, service *Service) {
	h := handler{service}
	router.Handle("GET /v1/inbox", httpapi.SmallBody, h.list)
	router.Handle("POST /v1/inbox/read", httpapi.SmallBody, h.markAll)
	router.Handle("PATCH /v1/inbox/{notification}", httpapi.SmallBody, h.mark)
	router.Handle("GET /v1/teams/{team}/tasks/{task}/subscription", httpapi.SmallBody, h.subscription)
	router.Handle("PUT /v1/teams/{team}/tasks/{task}/subscription", httpapi.SmallBody, h.subscribe)
	router.Handle("DELETE /v1/teams/{team}/tasks/{task}/subscription", httpapi.SmallBody, h.unsubscribe)
}
