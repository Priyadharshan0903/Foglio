package tasks

import (
	"context"
	"slices"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/changefeed"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database/db"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/httpapi"
	"github.com/jackc/pgx/v5/pgtype"
)

// links are the related tasks by kind. They are only those stored on this task: the other
// one shows the same relation from its side.
type links map[string][]pgtype.UUID

var linkKinds = []string{"blocked_by", "relates_to", "duplicates"}

func (f *Fields) links() links {
	return links{"blocked_by": f.BlockedBy, "relates_to": f.RelatesTo, "duplicates": f.Duplicates}
}

func validLinks(ids []pgtype.UUID) bool {
	if ids == nil || len(ids) > 20 {
		return false
	}
	seen := map[pgtype.UUID]bool{}
	for _, id := range ids {
		if !id.Valid || seen[id] {
			return false
		}
		seen[id] = true
	}
	return true
}

// saveRelations writes what differs from before. Two tasks have one relation at most, so a
// new one replaces the old, even one that is stored on the other task. Relations that this
// edit did not touch stay, which matters for an app that knows only blockers.
func saveRelations(ctx context.Context, w changefeed.Write, before links, f Fields) error {
	after := f.links()
	added, affected := map[pgtype.UUID]string{}, []pgtype.UUID{}
	for _, kind := range linkKinds {
		for _, id := range after[kind] {
			if slices.Contains(before[kind], id) {
				continue
			}
			if added[id] != "" {
				return httpapi.BadInput
			}
			added[id] = kind
			affected = append(affected, id)
		}
		for _, id := range before[kind] {
			if !slices.Contains(after[kind], id) {
				affected = append(affected, id)
			}
		}
	}
	if len(affected) == 0 {
		return checkCycle(ctx, w)
	}
	if err := w.Queries.RemoveRelations(ctx, db.RemoveRelationsParams{TeamID: w.Team, TaskID: w.Item, Ids: affected}); err != nil {
		return err
	}
	for _, kind := range linkKinds {
		ids := []pgtype.UUID{}
		for id, wanted := range added {
			if wanted == kind {
				ids = append(ids, id)
			}
		}
		saved, err := w.Queries.AddRelations(ctx, db.AddRelationsParams{TeamID: w.Team, TaskID: w.Item, Kind: kind, Ids: ids})
		if err != nil {
			return invalidReference(err)
		}
		if saved != int64(len(ids)) {
			return httpapi.BadInput
		}
	}
	if err := checkCycle(ctx, w); err != nil {
		return err
	}
	return RecordChanges(ctx, w.Queries, w.Team, w.Actor, affected)
}

// checkCycle runs after the parent and relations are saved. The team lock keeps two edits
// from each adding half of a loop.
func checkCycle(ctx context.Context, w changefeed.Write) error {
	circular, err := w.Queries.HasRelationCycle(ctx, db.HasRelationCycleParams{TeamID: w.Team, ID: w.Item})
	if err == nil && circular {
		return errCircular
	}
	return err
}
