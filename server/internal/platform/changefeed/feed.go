package changefeed

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"strconv"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database/db"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/httpapi"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/logging"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgtype"
	"github.com/jackc/pgx/v5/pgxpool"
)

const pageSize = 100

var errAhead = httpapi.NewError(409, "This Mac is ahead of the server. Sync again from the start.")

// Loader finds the current state of items of one kind. A deleted item is missing.
type Loader func(ctx context.Context, q *db.Queries, team pgtype.UUID, ids []pgtype.UUID) (map[pgtype.UUID]any, error)

// Items turns a module's Load function into a Loader.
func Items[T any](load func(context.Context, *db.Queries, pgtype.UUID, []pgtype.UUID) (map[pgtype.UUID]*T, error)) Loader {
	return func(ctx context.Context, q *db.Queries, team pgtype.UUID, ids []pgtype.UUID) (map[pgtype.UUID]any, error) {
		found, err := load(ctx, q, team, ids)
		items := make(map[pgtype.UUID]any, len(found))
		for id, item := range found {
			items[id] = item
		}
		return items, err
	}
}

// change sends the item under the name of its kind, or leaves it out when it was deleted.
type change struct {
	seq  int64
	kind string
	id   pgtype.UUID
	item any
}

func (c change) MarshalJSON() ([]byte, error) {
	fields := map[string]any{"seq": c.seq, "kind": c.kind, "id": c.id}
	if c.item != nil {
		fields[c.kind] = c.item
	}
	return json.Marshal(fields)
}

type page struct {
	Changes []change `json:"changes"`
	Cursor  int64    `json:"cursor"`
	HasMore bool     `json:"hasMore"`
}

type feed struct {
	pool    *pgxpool.Pool
	loaders map[string]Loader
}

// Register adds the route that every Mac follows to stay up to date. Each module that
// records changes has a loader here, by the kind it records.
func Register(router *httpapi.Router, pool *pgxpool.Pool, loaders map[string]Loader) {
	router.Handle("GET /v1/teams/{team}/changes", httpapi.SmallBody, feed{pool, loaders}.list)
}

func (f feed) list(r *http.Request, user pgtype.UUID) (any, error) {
	var team pgtype.UUID
	after := int64(0)
	var err error
	if raw := r.URL.Query().Get("after"); raw != "" {
		after, err = strconv.ParseInt(raw, 10, 64)
	}
	if err != nil || after < 0 || team.Scan(r.PathValue("team")) != nil {
		return nil, httpapi.BadInput
	}
	kinds := append([]string{}, r.URL.Query()["kind"]...)
	for _, kind := range kinds {
		if f.loaders[kind] == nil {
			return nil, httpapi.BadInput
		}
	}
	var result page
	err = database.Transaction(r.Context(), f.pool, func(ctx context.Context, q *db.Queries) (err error) {
		result, err = f.read(ctx, q, team, user, after, kinds)
		return err
	})
	return result, err
}

// read fails when a kind has no loader. Without its content, an item looks deleted, and
// every Mac would remove it. The last page ends at the team's newest change, so a reader of
// some kinds does not look through the others again.
func (f feed) read(ctx context.Context, q *db.Queries, team, user pgtype.UUID, after int64, kinds []string) (page, error) {
	last, err := q.TeamSeq(ctx, db.TeamSeqParams{TeamID: team, UserID: user})
	if errors.Is(err, pgx.ErrNoRows) {
		return page{}, ErrNoTeamAccess
	}
	if err != nil {
		return page{}, err
	}
	if after > last {
		return page{}, errAhead
	}
	rows, err := q.ListChanges(ctx, db.ListChangesParams{TeamID: team, After: after, Kinds: kinds, PageSize: pageSize + 1})
	if err != nil {
		return page{}, err
	}
	result := page{Changes: []change{}, Cursor: after, HasMore: len(rows) > pageSize}
	rows = rows[:min(len(rows), pageSize)]
	ids := map[string][]pgtype.UUID{}
	for _, row := range rows {
		ids[row.Kind] = append(ids[row.Kind], row.EntityID)
	}
	items := map[string]map[pgtype.UUID]any{}
	for kind, wanted := range ids {
		load := f.loaders[kind]
		if load == nil {
			return page{}, logging.Safe("no loader for changes of kind " + kind)
		}
		if items[kind], err = load(ctx, q, team, wanted); err != nil {
			return page{}, err
		}
	}
	for _, row := range rows {
		result.Changes = append(result.Changes, change{row.Seq, row.Kind, row.EntityID, items[row.Kind][row.EntityID]})
		result.Cursor = row.Seq
	}
	if !result.HasMore {
		result.Cursor = max(result.Cursor, last)
	}
	return result, nil
}
