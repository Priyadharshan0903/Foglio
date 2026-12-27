// Package notes holds a team's notes. Two people editing the same text never lose any of it.
package notes

import (
	"context"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/changefeed"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database/db"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/httpapi"
	"github.com/jackc/pgx/v5/pgtype"
	"github.com/jackc/pgx/v5/pgxpool"
)

// Kind marks a note in the team's changes.
const Kind = "note"

var errNotInTrash = httpapi.NewError(409, "Move this note to the trash before deleting it.")

type Service struct{ pool *pgxpool.Pool }

func NewService(pool *pgxpool.Pool) *Service { return &Service{pool} }

func (s *Service) Create(ctx context.Context, op changefeed.Operation, f Fields) (saved *Saved, err error) {
	if !f.valid() {
		return nil, httpapi.BadInput
	}
	err = database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		w, replayed, err := changefeed.Begin(ctx, q, op)
		if err != nil {
			return err
		}
		if !replayed {
			if err := insert(ctx, w, f, pgtype.UUID{}); err != nil {
				return err
			}
		}
		saved, err = load(ctx, w)
		return err
	})
	return saved, err
}

// Update never discards text. If the body changed since the edit began, the saved body
// stays and the incoming one becomes a separate note.
func (s *Service) Update(ctx context.Context, op changefeed.Operation, edit Edit) (saved *Saved, err error) {
	err = database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		w, replayed, err := changefeed.Begin(ctx, q, op)
		if err != nil {
			return err
		}
		saved, err = load(ctx, w)
		if err != nil || replayed {
			return err
		}
		if err := update(ctx, w, saved.Note, edit); err != nil {
			return err
		}
		saved, err = load(ctx, w)
		return err
	})
	return saved, err
}

func update(ctx context.Context, w changefeed.Write, current *Note, edit Edit) error {
	f, body := current.Fields, *current.Body
	baseVersion, err := edit(&f)
	if err != nil {
		return err
	}
	if !f.valid() {
		return httpapi.BadInput
	}
	if *f.Body != body {
		if baseVersion == nil {
			return httpapi.BadInput
		}
		if *baseVersion < current.bodyVersion {
			if err := keepConflictCopy(ctx, w, f); err != nil {
				return err
			}
			f.Body = &body
		}
	}
	if err := w.Queries.UpdateNote(ctx, db.UpdateNoteParams{TeamID: w.Team, ID: w.Item, Title: *f.Title, Body: *f.Body,
		Folder: *f.Folder, Pin: database.Text(f.Pin), Trashed: *f.Trashed}); err != nil {
		return err
	}
	return w.Record(ctx)
}

// keepConflictCopy uses the operation's ID as the copy's ID, so a retry finds the same
// copy instead of making another. The copy's change has no operation ID of its own,
// because that ID stands for the change to the original.
func keepConflictCopy(ctx context.Context, w changefeed.Write, f Fields) error {
	original, trashed := w.Item, false
	w.Item, w.ID, f.Trashed = w.ID, pgtype.UUID{}, &trashed
	return insert(ctx, w, f, original)
}

func insert(ctx context.Context, w changefeed.Write, f Fields, conflictOf pgtype.UUID) error {
	if err := w.CheckNew(ctx); err != nil {
		return err
	}
	if err := w.Queries.CreateNote(ctx, db.CreateNoteParams{TeamID: w.Team, ID: w.Item, Title: *f.Title, Body: *f.Body,
		Folder: *f.Folder, Pin: database.Text(f.Pin), ConflictOf: conflictOf, CreatedBy: w.Actor, Trashed: *f.Trashed}); err != nil {
		return err
	}
	return w.Record(ctx)
}

// Delete accepts only notes in the trash, so a note that a teammate has just restored is
// not lost to someone emptying an older view of the trash.
func (s *Service) Delete(ctx context.Context, op changefeed.Operation) error {
	return database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		w, replayed, err := changefeed.Begin(ctx, q, op)
		if err != nil || replayed {
			return err
		}
		saved, err := load(ctx, w)
		if err != nil {
			return err
		}
		if !*saved.Note.Trashed {
			return errNotInTrash
		}
		if err := q.DeleteNote(ctx, db.DeleteNoteParams{TeamID: w.Team, ID: w.Item}); err != nil {
			return err
		}
		return w.Record(ctx)
	})
}

// load also finds the conflict copy, whose ID is the operation that made it.
func load(ctx context.Context, w changefeed.Write) (*Saved, error) {
	notes, err := Load(ctx, w.Queries, w.Team, []pgtype.UUID{w.Item, w.ID})
	if err != nil {
		return nil, err
	}
	saved := &Saved{Note: notes[w.Item]}
	if saved.Note == nil {
		return nil, changefeed.ErrItemGone
	}
	if copied := notes[w.ID]; copied != nil && database.UUID(copied.ConflictOf) == w.Item {
		saved.ConflictCopy = copied
	}
	return saved, nil
}

// Load finds notes for the team's changes. The caller has already checked access. A
// deleted note is missing from the result.
func Load(ctx context.Context, q *db.Queries, team pgtype.UUID, ids []pgtype.UUID) (map[pgtype.UUID]*Note, error) {
	notes := make(map[pgtype.UUID]*Note, len(ids))
	if len(ids) == 0 {
		return notes, nil
	}
	rows, err := q.ListNotes(ctx, db.ListNotesParams{TeamID: team, Ids: ids})
	if err != nil {
		return nil, err
	}
	for _, row := range rows {
		notes[row.ID] = &Note{ID: row.ID, Version: row.Version, ConflictOf: database.UUIDOrNil(row.ConflictOf),
			CreatedBy: database.UUIDOrNil(row.CreatedBy), CreatedAt: row.CreatedAt.Time.UTC(), UpdatedAt: row.UpdatedAt.Time.UTC(), TrashedAt: database.TimeOrNil(row.TrashedAt),
			bodyVersion: row.BodyVersion,
			Fields: Fields{Title: &row.Title, Body: &row.Body, Folder: &row.Folder, Pin: database.TextOrNil(row.Pin),
				Trashed: &row.TrashedAt.Valid}}
	}
	return notes, nil
}
