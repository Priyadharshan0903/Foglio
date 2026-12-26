package httpapi

import (
	"errors"
	"net/http"
	"strconv"

	"github.com/Priyadharshan0903/Foglio/server/internal/database/db"
	"github.com/Priyadharshan0903/Foglio/server/internal/modules/notes"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/changefeed"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgtype"
)

const (
	maxContent  = 262_144
	changesPage = 100
)

type write struct{ changefeed.Write }

func beginWrite(r *http.Request, q *db.Queries, actor, taskID pgtype.UUID) (write, bool, error) {
	op, err := changefeed.FromRequest(r, actor, "task", taskID)
	if err != nil {
		return write{}, false, err
	}
	w, replayed, err := changefeed.Begin(r.Context(), q, op)
	return write{w}, replayed, err
}

func orNotFound(err error, problem *apiError) error {
	if errors.Is(err, pgx.ErrNoRows) {
		return problem
	}
	return err
}

// invalidReference turns a missing status, parent or blocker into a client error.
func invalidReference(err error) error {
	var pgErr *pgconn.PgError
	if errors.As(err, &pgErr) && (pgErr.Code == "23503" || pgErr.Code == "23514") {
		return badInput
	}
	return err
}

type change struct {
	Seq  int64       `json:"seq"`
	Kind string      `json:"kind"`
	ID   pgtype.UUID `json:"id"`
	Task *task       `json:"task,omitempty"`
	Note *notes.Note `json:"note,omitempty"`
}

type changePage struct {
	Changes []change `json:"changes"`
	Cursor  int64    `json:"cursor"`
	HasMore bool     `json:"hasMore"`
}

func listChanges(r *http.Request, q *db.Queries, actor pgtype.UUID) (any, error) {
	var teamID pgtype.UUID
	after := int64(0)
	var err error
	if raw := r.URL.Query().Get("after"); raw != "" {
		after, err = strconv.ParseInt(raw, 10, 64)
	}
	if err != nil || after < 0 || teamID.Scan(r.PathValue("team")) != nil {
		return nil, badInput
	}
	ctx := r.Context()
	last, err := q.TeamSeq(ctx, db.TeamSeqParams{TeamID: teamID, UserID: actor})
	if err != nil {
		return nil, orNotFound(err, noTeamAccess)
	}
	if after > last {
		return nil, newError(409, "This Mac is ahead of the server. Sync again from the start.")
	}
	rows, err := q.ListChanges(ctx, db.ListChangesParams{TeamID: teamID, After: after, PageSize: changesPage + 1})
	if err != nil {
		return nil, err
	}
	page := changePage{Changes: []change{}, Cursor: after, HasMore: len(rows) > changesPage}
	rows = rows[:min(len(rows), changesPage)]
	ids := map[string][]pgtype.UUID{}
	for _, row := range rows {
		ids[row.Kind] = append(ids[row.Kind], row.EntityID)
	}
	tasks, err := loadTasks(ctx, q, teamID, ids["task"])
	if err != nil {
		return nil, err
	}
	changed, err := notes.Load(ctx, q, teamID, ids["note"])
	if err != nil {
		return nil, err
	}
	for _, row := range rows {
		item := change{Seq: row.Seq, Kind: row.Kind, ID: row.EntityID}
		if row.Kind == "task" {
			item.Task = tasks[row.EntityID]
		} else {
			item.Note = changed[row.EntityID]
		}
		page.Changes = append(page.Changes, item)
		page.Cursor = row.Seq
	}
	return page, nil
}
