package httpapi

import (
	"context"
	"net/http"

	"github.com/Priyadharshan0903/Foglio/server/internal/database"
	"github.com/Priyadharshan0903/Foglio/server/internal/database/db"
	"github.com/Priyadharshan0903/Foglio/server/internal/modules/tasks"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/httpapi"
	"github.com/jackc/pgx/v5/pgtype"
	"github.com/jackc/pgx/v5/pgxpool"
)

type operation func(*http.Request, *db.Queries, pgtype.UUID) (any, error)

// afterCommit is an operation's answer when it still has to call GitHub, which must
// not happen while the transaction holds locks.
type afterCommit func(context.Context) (any, error)

// RegisterGitHub adds the GitHub routes that need a signed-in person. Each one runs in a
// single transaction.
func RegisterGitHub(router *httpapi.Router, pool *pgxpool.Pool, github *GitHub, taskService *tasks.Service) {
	handle := func(route string, op operation) {
		router.Handle(route, httpapi.SmallBody, func(r *http.Request, user pgtype.UUID) (response any, err error) {
			err = database.Transaction(r.Context(), pool, func(ctx context.Context, q *db.Queries) (err error) {
				response, err = op(r.WithContext(ctx), q, user)
				return err
			})
			if next, ok := response.(afterCommit); ok && err == nil {
				ctx, cancel := context.WithTimeout(r.Context(), githubTimeout)
				defer cancel()
				return next(ctx)
			}
			return response, err
		})
	}
	handle("GET /v1/orgs/{org}/github", github.show)
	handle("POST /v1/orgs/{org}/github/connect", github.start)
	handle("POST /v1/orgs/{org}/github/refresh", github.refresh)
	handle("DELETE /v1/orgs/{org}/github/{installation}", github.disconnect)
	handle("POST /v1/teams/{team}/tasks/{task}/pull-requests", links{taskService}.add)
	handle("DELETE /v1/teams/{team}/tasks/{task}/pull-requests/{repository}/{number}", links{taskService}.remove)
	handle("GET /v1/teams/{team}/repositories", listRepositories)
	handle("PUT /v1/teams/{team}/repositories/{repository}", github.connectRepository)
	handle("DELETE /v1/teams/{team}/repositories/{repository}", disconnectRepository)
}
