package github

import (
	"net/http"
	"strconv"

	"github.com/Priyadharshan0903/Foglio/server/internal/modules/tasks"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/changefeed"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/httpapi"
	"github.com/jackc/pgx/v5/pgtype"
)

type handler struct{ service *Service }

func (h handler) show(r *http.Request, user pgtype.UUID) (any, error) {
	var org pgtype.UUID
	if org.Scan(r.PathValue("org")) != nil {
		return nil, httpapi.BadInput
	}
	return h.service.Show(r.Context(), org, user)
}

func (h handler) connect(r *http.Request, user pgtype.UUID) (any, error) {
	var org pgtype.UUID
	if org.Scan(r.PathValue("org")) != nil {
		return nil, httpapi.BadInput
	}
	url, err := h.service.Connect(r.Context(), org, user)
	return map[string]string{"url": url}, err
}

func (h handler) refresh(r *http.Request, user pgtype.UUID) (any, error) {
	var org pgtype.UUID
	if org.Scan(r.PathValue("org")) != nil {
		return nil, httpapi.BadInput
	}
	return h.service.Refresh(r.Context(), org, user)
}

func (h handler) disconnect(r *http.Request, user pgtype.UUID) (any, error) {
	var org pgtype.UUID
	installation, err := strconv.ParseInt(r.PathValue("installation"), 10, 64)
	if org.Scan(r.PathValue("org")) != nil || err != nil || r.ContentLength != 0 {
		return nil, httpapi.BadInput
	}
	return nil, h.service.Disconnect(r.Context(), org, user, installation)
}

func (h handler) repositories(r *http.Request, user pgtype.UUID) (any, error) {
	var team pgtype.UUID
	if team.Scan(r.PathValue("team")) != nil {
		return nil, httpapi.BadInput
	}
	list, err := h.service.Repositories(r.Context(), team, user)
	return map[string][]Repository{"repositories": list}, err
}

func (h handler) connectRepository(r *http.Request, user pgtype.UUID) (any, error) {
	team, repository, err := teamRepository(r)
	if err != nil {
		return nil, err
	}
	list, err := h.service.ConnectRepository(r.Context(), team, user, repository)
	return map[string][]Repository{"repositories": list}, err
}

func (h handler) disconnectRepository(r *http.Request, user pgtype.UUID) (any, error) {
	team, repository, err := teamRepository(r)
	if err != nil {
		return nil, err
	}
	return nil, h.service.DisconnectRepository(r.Context(), team, user, repository)
}

func teamRepository(r *http.Request) (team pgtype.UUID, repository int64, err error) {
	repository, err = strconv.ParseInt(r.PathValue("repository"), 10, 64)
	if team.Scan(r.PathValue("team")) != nil || err != nil || r.ContentLength != 0 {
		return team, 0, httpapi.BadInput
	}
	return team, repository, nil
}

func (h handler) link(r *http.Request, user pgtype.UUID) (any, error) {
	var task pgtype.UUID
	var input struct {
		URL string `json:"url"`
	}
	if task.Scan(r.PathValue("task")) != nil || !httpapi.Read(r, &input) {
		return nil, httpapi.BadInput
	}
	op, err := changefeed.FromRequest(r, user, tasks.Kind, task)
	if err != nil {
		return nil, err
	}
	return h.service.Link(r.Context(), op, input.URL)
}

func (h handler) unlink(r *http.Request, user pgtype.UUID) (any, error) {
	var task pgtype.UUID
	repository, repositoryErr := strconv.ParseInt(r.PathValue("repository"), 10, 64)
	number, numberErr := strconv.ParseInt(r.PathValue("number"), 10, 64)
	if task.Scan(r.PathValue("task")) != nil || repositoryErr != nil || numberErr != nil || r.ContentLength != 0 {
		return nil, httpapi.BadInput
	}
	op, err := changefeed.FromRequest(r, user, tasks.Kind, task)
	if err != nil {
		return nil, err
	}
	return nil, h.service.Unlink(r.Context(), op, repository, number)
}
