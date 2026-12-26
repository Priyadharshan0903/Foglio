package notes

import (
	"strings"
	"time"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database"
	"github.com/jackc/pgx/v5/pgtype"
)

const maxBody = 262_144

// Fields are what a client can edit. Pointers tell a JSON null from a value.
type Fields struct {
	Title   *string `json:"title"`
	Body    *string `json:"body"`
	Folder  *string `json:"folder"`
	Pin     *string `json:"pin"`
	Trashed *bool   `json:"trashed"`
}

func (f *Fields) valid() bool {
	return database.ValidText(f.Title, 500) && database.ValidText(f.Body, maxBody) && database.ValidText(f.Folder, 120) &&
		strings.TrimSpace(*f.Folder) != "" && database.ValidOptionalText(f.Pin, 500) && f.Trashed != nil
}

type Note struct {
	ID      pgtype.UUID `json:"id"`
	Version int64       `json:"version"`
	Fields
	ConflictOf *pgtype.UUID `json:"conflictOf"`
	CreatedBy  *pgtype.UUID `json:"createdBy"`
	CreatedAt  time.Time    `json:"createdAt"`
	UpdatedAt  time.Time    `json:"updatedAt"`
	TrashedAt  *time.Time   `json:"trashedAt"`

	bodyVersion int64
}

// Saved is a note after a write, and the conflict copy if that write made one.
type Saved struct {
	Note         *Note `json:"note"`
	ConflictCopy *Note `json:"conflictCopy,omitempty"`
}

// Edit changes the fields it wants to and leaves the rest. It returns the version the
// person was looking at, which is needed only when the body changes.
type Edit func(*Fields) (baseVersion *int64, err error)
