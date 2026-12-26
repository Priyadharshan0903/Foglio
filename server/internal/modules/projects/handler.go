package projects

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
	projects, err := h.service.List(r.Context(), team, user)
	return map[string][]*Project{"projects": projects}, err
}

func (h handler) create(r *http.Request, user pgtype.UUID) (any, error) {
	description, status := "", "backlog"
	input := struct {
		ID pgtype.UUID `json:"id"`
		Fields
	}{Fields: Fields{Description: &description, Status: &status}}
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

func (h handler) addTeam(r *http.Request, user pgtype.UUID) (any, error) {
	op, other, err := teamOperation(r, user)
	if err != nil {
		return nil, err
	}
	return h.service.AddTeam(r.Context(), op, other)
}

func (h handler) removeTeam(r *http.Request, user pgtype.UUID) (any, error) {
	op, other, err := teamOperation(r, user)
	if err != nil {
		return nil, err
	}
	return nil, h.service.RemoveTeam(r.Context(), op, other)
}

func teamOperation(r *http.Request, user pgtype.UUID) (op changefeed.Operation, other pgtype.UUID, err error) {
	if other.Scan(r.PathValue("other")) != nil || r.ContentLength != 0 {
		return op, other, httpapi.BadInput
	}
	op, err = operation(r, user)
	return op, other, err
}

func operation(r *http.Request, user pgtype.UUID) (changefeed.Operation, error) {
	var id pgtype.UUID
	if id.Scan(r.PathValue("project")) != nil {
		return changefeed.Operation{}, httpapi.BadInput
	}
	return changefeed.FromRequest(r, user, Kind, id)
}
