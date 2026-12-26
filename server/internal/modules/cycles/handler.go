package cycles

import (
	"net/http"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/changefeed"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/httpapi"
	"github.com/jackc/pgx/v5/pgtype"
)

type handler struct{ service *Service }

func (h handler) list(r *http.Request, user pgtype.UUID) (any, error) {
	var team pgtype.UUID
	if team.Scan(r.PathValue("team")) != nil {
		return nil, httpapi.BadInput
	}
	cycles, err := h.service.List(r.Context(), team, user)
	return map[string][]Cycle{"cycles": cycles}, err
}

func (h handler) create(r *http.Request, user pgtype.UUID) (any, error) {
	var input struct {
		ID pgtype.UUID `json:"id"`
		Fields
	}
	if !httpapi.Read(r, &input) || !input.ID.Valid {
		return nil, httpapi.BadInput
	}
	op, err := changefeed.FromRequest(r, user, Kind, input.ID)
	if err != nil {
		return nil, err
	}
	return h.service.Create(r.Context(), op, input.Fields)
}

func (h handler) update(r *http.Request, user pgtype.UUID) (any, error) {
	op, err := operation(r, user)
	if err != nil {
		return nil, err
	}
	return h.service.Update(r.Context(), op, func(f *Fields) error {
		if !httpapi.Read(r, f) {
			return httpapi.BadInput
		}
		return nil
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
	if id.Scan(r.PathValue("cycle")) != nil {
		return changefeed.Operation{}, httpapi.BadInput
	}
	return changefeed.FromRequest(r, user, Kind, id)
}
