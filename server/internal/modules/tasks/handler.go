package tasks

import (
	"net/http"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/changefeed"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/httpapi"
	"github.com/jackc/pgx/v5/pgtype"
)

type handler struct{ service *Service }

func (h handler) statuses(r *http.Request, user pgtype.UUID) (any, error) {
	var team pgtype.UUID
	if team.Scan(r.PathValue("team")) != nil {
		return nil, httpapi.BadInput
	}
	statuses, err := h.service.Statuses(r.Context(), team, user)
	return map[string][]Status{"statuses": statuses}, err
}

func (h handler) create(r *http.Request, user pgtype.UUID) (any, error) {
	description, plain, priority := "", "task", int32(0)
	input := struct {
		ID pgtype.UUID `json:"id"`
		Fields
	}{Fields: Fields{Description: &description, Type: &plain, Priority: &priority, Labels: []string{}, BlockedBy: []pgtype.UUID{}}}
	if !httpapi.Read(r, &input) || !input.ID.Valid {
		return nil, httpapi.BadInput
	}
	op, err := changefeed.FromRequest(r, user, Kind, input.ID)
	if err != nil {
		return nil, err
	}
	return h.service.Create(r.Context(), op, input.Fields)
}

// update decodes the request over the saved fields, so those that were not sent keep any
// value a teammate saved in the meantime.
func (h handler) update(r *http.Request, user pgtype.UUID) (any, error) {
	op, err := operation(r, user)
	if err != nil {
		return nil, err
	}
	return h.service.Update(r.Context(), op, func(f *Fields) (*int64, error) {
		input := struct {
			BaseVersion *int64 `json:"baseVersion"`
			*Fields
		}{Fields: f}
		if !httpapi.Read(r, &input) {
			return nil, httpapi.BadInput
		}
		return input.BaseVersion, nil
	})
}

func (h handler) delete(r *http.Request, user pgtype.UUID) (any, error) {
	op, err := operation(r, user)
	if err != nil {
		return nil, err
	}
	if r.ContentLength != 0 {
		return nil, httpapi.BadInput
	}
	return nil, h.service.Delete(r.Context(), op)
}

func operation(r *http.Request, user pgtype.UUID) (changefeed.Operation, error) {
	var id pgtype.UUID
	if id.Scan(r.PathValue("task")) != nil {
		return changefeed.Operation{}, httpapi.BadInput
	}
	return changefeed.FromRequest(r, user, Kind, id)
}
