package tasks

import (
	"net/http"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/changefeed"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/httpapi"
	"github.com/jackc/pgx/v5/pgtype"
)

func (h handler) labels(r *http.Request, user pgtype.UUID) (any, error) {
	var team pgtype.UUID
	if team.Scan(r.PathValue("team")) != nil {
		return nil, httpapi.BadInput
	}
	labels, err := h.service.Labels(r.Context(), team, user)
	return map[string][]Label{"labels": labels}, err
}

func (h handler) addLabel(r *http.Request, user pgtype.UUID) (any, error) {
	var input struct {
		ID pgtype.UUID `json:"id"`
		LabelFields
	}
	if !httpapi.Read(r, &input) || !input.ID.Valid {
		return nil, httpapi.BadInput
	}
	op, err := changefeed.FromRequest(r, user, LabelKind, input.ID)
	if err != nil {
		return nil, err
	}
	return h.service.AddLabel(r.Context(), op, input.LabelFields)
}

func (h handler) editLabel(r *http.Request, user pgtype.UUID) (any, error) {
	op, err := labelOperation(r, user)
	if err != nil {
		return nil, err
	}
	return h.service.EditLabel(r.Context(), op, func(f *LabelFields) error {
		if !httpapi.Read(r, f) {
			return httpapi.BadInput
		}
		return nil
	})
}

func (h handler) deleteLabel(r *http.Request, user pgtype.UUID) (any, error) {
	op, err := labelOperation(r, user)
	if err != nil {
		return nil, err
	}
	if r.ContentLength != 0 {
		return nil, httpapi.BadInput
	}
	return nil, h.service.DeleteLabel(r.Context(), op)
}

func labelOperation(r *http.Request, user pgtype.UUID) (changefeed.Operation, error) {
	var id pgtype.UUID
	if id.Scan(r.PathValue("label")) != nil {
		return changefeed.Operation{}, httpapi.BadInput
	}
	return changefeed.FromRequest(r, user, LabelKind, id)
}
