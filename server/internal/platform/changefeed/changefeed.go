// Package changefeed saves a team's changes in one order, so every Mac can catch up.
package changefeed

import (
	"context"
	"errors"
	"net/http"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database/db"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/httpapi"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgtype"
)

var (
	ErrNoTeamAccess = httpapi.NewError(403, "You don’t have access to this team.")
	ErrItemGone     = httpapi.NewError(404, "This item no longer exists.")
	ErrIDInUse      = httpapi.NewError(409, "This ID has already been used.")
)

// Operation is one thing a client asked to do to one item. Sending it again with the same
// ID changes nothing.
type Operation struct {
	ID, Team, Actor, Item pgtype.UUID
	Kind                  string
}

// FromRequest reads the team from the path and the operation's ID from its header.
func FromRequest(r *http.Request, actor pgtype.UUID, kind string, item pgtype.UUID) (Operation, error) {
	op := Operation{Actor: actor, Item: item, Kind: kind}
	if op.Team.Scan(r.PathValue("team")) != nil || op.ID.Scan(r.Header.Get("Idempotency-Key")) != nil {
		return op, httpapi.BadInput
	}
	return op, nil
}

// Write is an operation that holds the team's lock until its transaction ends.
type Write struct {
	Operation
	Queries *db.Queries
}

// Begin checks access and locks the team, so it comes first in every write. It reports
// replayed when this operation was already saved, for example because the response was
// lost. The caller then returns the item's current state.
func Begin(ctx context.Context, q *db.Queries, op Operation) (w Write, replayed bool, err error) {
	w = Write{op, q}
	_, err = q.LockTeam(ctx, db.LockTeamParams{TeamID: op.Team, UserID: op.Actor})
	if errors.Is(err, pgx.ErrNoRows) {
		return w, false, ErrNoTeamAccess
	}
	if err != nil {
		return w, false, err
	}
	saved, err := q.FindOperation(ctx, db.FindOperationParams{TeamID: op.Team, OpID: op.ID})
	if errors.Is(err, pgx.ErrNoRows) {
		return w, false, nil
	}
	if err == nil && (saved.Kind != op.Kind || saved.EntityID != op.Item) {
		err = ErrIDInUse
	}
	return w, true, err
}

// Record makes other Macs fetch the item again. It belongs in the same transaction as the change.
func (w Write) Record(ctx context.Context) error {
	_, err := w.RecordNumber(ctx)
	return err
}

// RecordNumber is Record for a module that keeps details about the change under its number.
func (w Write) RecordNumber(ctx context.Context) (int64, error) {
	return w.Queries.RecordChange(ctx, db.RecordChangeParams{TeamID: w.Team, Kind: w.Kind, EntityID: w.Item, OpID: w.ID, ActorID: w.Actor})
}

// RecordItems makes other Macs fetch several items of one kind that this change also
// affects. It returns the number of each item's change. The caller holds the team's lock.
func RecordItems(ctx context.Context, q *db.Queries, team, actor pgtype.UUID, kind string, ids []pgtype.UUID) (map[pgtype.UUID]int64, error) {
	numbers := make(map[pgtype.UUID]int64, len(ids))
	if len(ids) == 0 {
		return numbers, nil
	}
	rows, err := q.RecordChanges(ctx, db.RecordChangesParams{Ids: ids, TeamID: team, Kind: kind, ActorID: actor})
	for _, row := range rows {
		numbers[row.EntityID] = row.Seq
	}
	return numbers, err
}

// CheckNew also refuses the ID of a deleted item, so a late create cannot bring it back.
func (w Write) CheckNew(ctx context.Context) error {
	used, err := w.Queries.WasRecorded(ctx, db.WasRecordedParams{TeamID: w.Team, Kind: w.Kind, EntityID: w.Item})
	if err == nil && used {
		return ErrIDInUse
	}
	return err
}

// RequireMember checks access for a request that only reads.
func RequireMember(ctx context.Context, q *db.Queries, team, user pgtype.UUID) error {
	member, err := q.IsTeamMember(ctx, db.IsTeamMemberParams{TeamID: team, UserID: user})
	if err == nil && !member {
		return ErrNoTeamAccess
	}
	return err
}

// RequireManager allows only an owner or admin who is on the team.
func RequireManager(ctx context.Context, q *db.Queries, team, user pgtype.UUID) error {
	manager, err := q.IsTeamManager(ctx, db.IsTeamManagerParams{TeamID: team, UserID: user})
	if err == nil && !manager {
		return httpapi.Forbidden
	}
	return err
}
