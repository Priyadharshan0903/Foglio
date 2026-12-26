package tasks

import "github.com/Priyadharshan0903/Foglio/server/internal/platform/httpapi"

// Register adds the task routes. Reading tasks goes through the team's changes.
func Register(router *httpapi.Router, service *Service) {
	h := handler{service}
	router.Handle("GET /v1/teams/{team}/statuses", httpapi.SmallBody, h.statuses)
	router.Handle("POST /v1/teams/{team}/statuses", httpapi.SmallBody, h.addStatus)
	router.Handle("PATCH /v1/teams/{team}/statuses/{status}", httpapi.SmallBody, h.editStatus)
	router.Handle("DELETE /v1/teams/{team}/statuses/{status}", httpapi.SmallBody, h.deleteStatus)
	router.Handle("GET /v1/teams/{team}/labels", httpapi.SmallBody, h.labels)
	router.Handle("POST /v1/teams/{team}/labels", httpapi.SmallBody, h.addLabel)
	router.Handle("PATCH /v1/teams/{team}/labels/{label}", httpapi.SmallBody, h.editLabel)
	router.Handle("DELETE /v1/teams/{team}/labels/{label}", httpapi.SmallBody, h.deleteLabel)
	router.Handle("POST /v1/teams/{team}/tasks", httpapi.ContentBody, h.create)
	router.Handle("PATCH /v1/teams/{team}/tasks/{task}", httpapi.ContentBody, h.update)
	router.Handle("DELETE /v1/teams/{team}/tasks/{task}", httpapi.SmallBody, h.delete)
	router.Handle("GET /v1/teams/{team}/tasks/trash", httpapi.SmallBody, h.trash)
	router.Handle("POST /v1/teams/{team}/tasks/{task}/restore", httpapi.SmallBody, h.restore)
	router.Handle("GET /v1/teams/{team}/tasks/{task}/history", httpapi.SmallBody, h.history)
}
