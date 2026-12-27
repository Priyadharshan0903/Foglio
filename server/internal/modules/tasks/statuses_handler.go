package tasks

import (
	"net/http"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/changefeed"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/httpapi"
	"github.com/jackc/pgx/v5/pgtype"
)

func (h handler) statuses(r *http.Request, user pgtype.UUID) (any, error) {
	var team pgtype.UUID
	if team.Scan(r.PathValue("team")) != nil {
		return nil, httpapi.BadInput
	}
	return h.service.Statuses(r.Context(), team, user)
}

func (h handler) addStatus(r *http.Request, user pgtype.UUID) (any, error) {
	var status Status
	op, err := statusOperation(r, user)
	if err != nil {
		return nil, err
	}
	if !httpapi.Read(r, &status) {
		return nil, httpapi.BadInput
	}
	return h.service.AddStatus(r.Context(), op, status)
}

// editStatus decodes the request over what is saved, so a missing color stays and a null one
// is removed.
func (h handler) editStatus(r *http.Request, user pgtype.UUID) (any, error) {
	op, err := statusOperation(r, user)
	if err != nil {
		return nil, err
	}
	return h.service.EditStatus(r.Context(), op, r.PathValue("status"), func(f *StatusFields) error {
		if !httpapi.Read(r, f) {
			return httpapi.BadInput
		}
		return nil
	})
}

func (h handler) deleteStatus(r *http.Request, user pgtype.UUID) (any, error) {
	op, err := statusOperation(r, user)
	if err != nil {
		return nil, err
	}
	if r.ContentLength != 0 {
		return nil, httpapi.BadInput
	}
	return nil, h.service.DeleteStatus(r.Context(), op, r.PathValue("status"), r.URL.Query().Get("moveTo"))
}

// statusOperation names the team as the item, because its statuses change as one list.
func statusOperation(r *http.Request, user pgtype.UUID) (changefeed.Operation, error) {
	op, err := changefeed.FromRequest(r, user, StatusKind, pgtype.UUID{})
	op.Item = op.Team
	return op, err
}
