package httpapi

import (
	"context"
	"errors"
	"net/http"
	"strconv"
	"strings"
	"unicode/utf8"

	"github.com/Priyadharshan0903/Foglio/server/internal/database/db"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgtype"
)

const (
	maxContentBody = 2 << 20
	maxContent     = 262_144
	changesPage    = 100
)

var (
	noTeamAccess = &apiError{403, "You don’t have access to this team."}
	itemGone     = &apiError{404, "This item no longer exists."}
	idInUse      = &apiError{409, "This ID has already been used."}
)

// write is one client operation on one item. The team row stays locked until
// the transaction ends.
type write struct {
	q                       *db.Queries
	team, actor, entity, op pgtype.UUID
	kind                    string
}

// beginWrite reports replayed when this operation was already saved, for example
// because the response was lost. The caller then returns the item's current state.
func beginWrite(r *http.Request, q *db.Queries, actor, entity pgtype.UUID, kind string) (w write, replayed bool, err error) {
	w = write{q: q, actor: actor, entity: entity, kind: kind}
	if w.team.Scan(r.PathValue("team")) != nil || w.op.Scan(r.Header.Get("Idempotency-Key")) != nil {
		return w, false, badInput
	}
	ctx := r.Context()
	if _, err = q.LockTeam(ctx, db.LockTeamParams{TeamID: w.team, UserID: actor}); err != nil {
		return w, false, orNotFound(err, noTeamAccess)
	}
	saved, err := q.FindOperation(ctx, db.FindOperationParams{TeamID: w.team, OpID: w.op})
	if errors.Is(err, pgx.ErrNoRows) {
		return w, false, nil
	}
	if err == nil && (saved.Kind != kind || saved.EntityID != entity) {
		err = idInUse
	}
	return w, true, err
}

func (w write) record(ctx context.Context) error {
	return w.q.RecordChange(ctx, db.RecordChangeParams{TeamID: w.team, Kind: w.kind, EntityID: w.entity, OpID: w.op, ActorID: w.actor})
}

// checkNew also refuses the ID of a deleted item, so a late create cannot bring it back.
func (w write) checkNew(ctx context.Context) error {
	used, err := w.q.WasRecorded(ctx, db.WasRecordedParams{TeamID: w.team, Kind: w.kind, EntityID: w.entity})
	if err == nil && used {
		return idInUse
	}
	return err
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

// validText also rejects NUL, which JSON allows and PostgreSQL text does not.
func validText(s *string, limit int) bool {
	return s != nil && utf8.RuneCountInString(*s) <= limit && !strings.ContainsRune(*s, 0)
}

func optionalText(s *string, limit int) bool { return s == nil || validText(s, limit) }

func text(s *string) pgtype.Text {
	if s == nil {
		return pgtype.Text{}
	}
	return pgtype.Text{String: *s, Valid: true}
}

func textOrNil(t pgtype.Text) *string {
	if !t.Valid {
		return nil
	}
	return &t.String
}

type change struct {
	Seq  int64       `json:"seq"`
	Kind string      `json:"kind"`
	ID   pgtype.UUID `json:"id"`
	Task *task       `json:"task,omitempty"`
	Note *note       `json:"note,omitempty"`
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
		return nil, &apiError{409, "This Mac is ahead of the server. Sync again from the start."}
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
	notes, err := loadNotes(ctx, q, teamID, ids["note"])
	if err != nil {
		return nil, err
	}
	for _, row := range rows {
		item := change{Seq: row.Seq, Kind: row.Kind, ID: row.EntityID}
		if row.Kind == "task" {
			item.Task = tasks[row.EntityID]
		} else {
			item.Note = notes[row.EntityID]
		}
		page.Changes = append(page.Changes, item)
		page.Cursor = row.Seq
	}
	return page, nil
}
