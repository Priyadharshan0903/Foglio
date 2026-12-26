package inbox

import (
	"math"
	"net/http"
	"strconv"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/httpapi"
	"github.com/jackc/pgx/v5/pgtype"
)

type handler struct{ service *Service }

func (h handler) list(r *http.Request, user pgtype.UUID) (any, error) {
	before := int64(math.MaxInt64)
	if raw := r.URL.Query().Get("before"); raw != "" {
		var err error
		if before, err = strconv.ParseInt(raw, 10, 64); err != nil || before < 1 {
			return nil, httpapi.BadInput
		}
	}
	return h.service.List(r.Context(), user, before)
}

func (h handler) mark(r *http.Request, user pgtype.UUID) (any, error) {
	var input struct {
		Read *bool `json:"read"`
	}
	id, err := strconv.ParseInt(r.PathValue("notification"), 10, 64)
	if err != nil || !httpapi.Read(r, &input) || input.Read == nil {
		return nil, httpapi.BadInput
	}
	return nil, h.service.Mark(r.Context(), user, id, *input.Read)
}

func (h handler) markAll(r *http.Request, user pgtype.UUID) (any, error) {
	var input struct {
		UpTo *int64 `json:"upTo"`
	}
	if !httpapi.Read(r, &input) || input.UpTo == nil {
		return nil, httpapi.BadInput
	}
	return nil, h.service.MarkAll(r.Context(), user, *input.UpTo)
}

func (h handler) subscription(r *http.Request, user pgtype.UUID) (any, error) {
	return h.setSubscription(r, user, nil)
}

func (h handler) subscribe(r *http.Request, user pgtype.UUID) (any, error) {
	subscribed := true
	return h.setSubscription(r, user, &subscribed)
}

func (h handler) unsubscribe(r *http.Request, user pgtype.UUID) (any, error) {
	subscribed := false
	return h.setSubscription(r, user, &subscribed)
}

func (h handler) setSubscription(r *http.Request, user pgtype.UUID, subscribed *bool) (any, error) {
	var team, task pgtype.UUID
	if team.Scan(r.PathValue("team")) != nil || task.Scan(r.PathValue("task")) != nil || r.ContentLength != 0 {
		return nil, httpapi.BadInput
	}
	return h.service.Subscription(r.Context(), team, task, user, subscribed)
}
