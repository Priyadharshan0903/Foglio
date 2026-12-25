package httpapi

import (
	"context"
	"net/http"
	"strings"
	"time"

	"github.com/Priyadharshan0903/Foglio/server/internal/database/db"
	"github.com/jackc/pgx/v5/pgtype"
)

type noteFields struct {
	Title   *string `json:"title"`
	Body    *string `json:"body"`
	Folder  *string `json:"folder"`
	Pin     *string `json:"pin"`
	Trashed *bool   `json:"trashed"`
}

type note struct {
	ID      pgtype.UUID `json:"id"`
	Version int64       `json:"version"`
	noteFields
	ConflictOf *pgtype.UUID `json:"conflictOf"`
	CreatedAt  time.Time    `json:"createdAt"`
	UpdatedAt  time.Time    `json:"updatedAt"`
	TrashedAt  *time.Time   `json:"trashedAt"`

	bodyVersion int64
}

type savedNote struct {
	Note         *note `json:"note"`
	ConflictCopy *note `json:"conflictCopy,omitempty"`
}

func loadNotes(ctx context.Context, q *db.Queries, teamID pgtype.UUID, ids []pgtype.UUID) (map[pgtype.UUID]*note, error) {
	notes := make(map[pgtype.UUID]*note, len(ids))
	if len(ids) == 0 {
		return notes, nil
	}
	rows, err := q.ListNotes(ctx, db.ListNotesParams{TeamID: teamID, Ids: ids})
	if err != nil {
		return nil, err
	}
	for _, row := range rows {
		notes[row.ID] = &note{ID: row.ID, Version: row.Version, ConflictOf: uuidOrNil(row.ConflictOf),
			CreatedAt: row.CreatedAt.Time.UTC(), UpdatedAt: row.UpdatedAt.Time.UTC(), TrashedAt: timeOrNil(row.TrashedAt),
			bodyVersion: row.BodyVersion,
			noteFields: noteFields{Title: &row.Title, Body: &row.Body, Folder: &row.Folder, Pin: textOrNil(row.Pin),
				Trashed: &row.TrashedAt.Valid}}
	}
	return notes, nil
}

// savedNote also finds the conflict copy, whose ID is the operation that made it.
func (w write) savedNote(ctx context.Context) (*savedNote, error) {
	notes, err := loadNotes(ctx, w.q, w.team, []pgtype.UUID{w.entity, w.op})
	if err != nil {
		return nil, err
	}
	result := &savedNote{Note: notes[w.entity]}
	if result.Note == nil {
		return nil, itemGone
	}
	if copied := notes[w.op]; copied != nil && uuidValue(copied.ConflictOf) == w.entity {
		result.ConflictCopy = copied
	}
	return result, nil
}

func (f *noteFields) valid() bool {
	return validText(f.Title, 500) && validText(f.Body, maxContent) && validText(f.Folder, 120) &&
		strings.TrimSpace(*f.Folder) != "" && optionalText(f.Pin, 500) && f.Trashed != nil
}

func createNote(r *http.Request, q *db.Queries, actor pgtype.UUID) (any, error) {
	title, body, trashed := "", "", false
	input := struct {
		ID pgtype.UUID `json:"id"`
		noteFields
	}{noteFields: noteFields{Title: &title, Body: &body, Trashed: &trashed}}
	if !read(r, &input) || !input.ID.Valid || !input.valid() {
		return nil, badInput
	}
	ctx, f := r.Context(), input.noteFields
	w, replayed, err := beginWrite(r, q, actor, input.ID, "note")
	if err != nil {
		return nil, err
	}
	if replayed {
		return w.savedNote(ctx)
	}
	if err := w.checkNew(ctx); err != nil {
		return nil, err
	}
	if err := q.CreateNote(ctx, db.CreateNoteParams{TeamID: w.team, ID: w.entity, Title: *f.Title, Body: *f.Body,
		Folder: *f.Folder, Pin: text(f.Pin), Trashed: *f.Trashed}); err != nil {
		return nil, err
	}
	if err := w.record(ctx); err != nil {
		return nil, err
	}
	return w.savedNote(ctx)
}

// updateNote never discards text. If the body changed since the edit began, the
// saved body stays and the incoming one becomes a separate note.
func updateNote(r *http.Request, q *db.Queries, actor pgtype.UUID) (any, error) {
	var id pgtype.UUID
	if id.Scan(r.PathValue("note")) != nil {
		return nil, badInput
	}
	w, replayed, err := beginWrite(r, q, actor, id, "note")
	if err != nil {
		return nil, err
	}
	ctx := r.Context()
	saved, err := w.savedNote(ctx)
	if err != nil || replayed {
		return saved, err
	}
	current := saved.Note
	body := *current.Body
	input := struct {
		BaseVersion *int64 `json:"baseVersion"`
		noteFields
	}{noteFields: current.noteFields}
	if !read(r, &input) || !input.valid() {
		return nil, badInput
	}
	f := input.noteFields
	if *f.Body != body {
		if input.BaseVersion == nil {
			return nil, badInput
		}
		if *input.BaseVersion < current.bodyVersion {
			if err := w.keepConflictCopy(ctx, f); err != nil {
				return nil, err
			}
			f.Body = &body
		}
	}
	if err := q.UpdateNote(ctx, db.UpdateNoteParams{TeamID: w.team, ID: w.entity, Title: *f.Title, Body: *f.Body,
		Folder: *f.Folder, Pin: text(f.Pin), Trashed: *f.Trashed}); err != nil {
		return nil, err
	}
	if err := w.record(ctx); err != nil {
		return nil, err
	}
	return w.savedNote(ctx)
}

// keepConflictCopy uses the operation ID as the copy's ID, so a retry finds the
// same copy instead of making another.
func (w write) keepConflictCopy(ctx context.Context, f noteFields) error {
	copied := write{q: w.q, team: w.team, actor: w.actor, entity: w.op, kind: w.kind}
	if err := copied.checkNew(ctx); err != nil {
		return err
	}
	if err := w.q.CreateNote(ctx, db.CreateNoteParams{TeamID: w.team, ID: copied.entity, Title: *f.Title, Body: *f.Body,
		Folder: *f.Folder, Pin: text(f.Pin), ConflictOf: w.entity}); err != nil {
		return err
	}
	return copied.record(ctx)
}

// deleteNote accepts only notes in the trash, so a note that a teammate has just
// restored is not lost to someone emptying an older view of the trash.
func deleteNote(r *http.Request, q *db.Queries, actor pgtype.UUID) (any, error) {
	var id pgtype.UUID
	if id.Scan(r.PathValue("note")) != nil || r.ContentLength != 0 {
		return nil, badInput
	}
	w, replayed, err := beginWrite(r, q, actor, id, "note")
	if err != nil || replayed {
		return nil, err
	}
	ctx := r.Context()
	saved, err := w.savedNote(ctx)
	if err != nil {
		return nil, err
	}
	if !*saved.Note.Trashed {
		return nil, &apiError{409, "Move this note to the trash before deleting it."}
	}
	if err := q.DeleteNote(ctx, db.DeleteNoteParams{TeamID: w.team, ID: id}); err != nil {
		return nil, err
	}
	return nil, w.record(ctx)
}
