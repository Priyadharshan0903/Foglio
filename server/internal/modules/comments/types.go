package comments

import (
	"strings"
	"time"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database"
	"github.com/jackc/pgx/v5/pgtype"
)

const maxBody = 20_000

// Comment has an empty body after it was deleted, when replies keep its thread.
type Comment struct {
	ID         pgtype.UUID  `json:"id"`
	TaskID     pgtype.UUID  `json:"taskId"`
	ParentID   *pgtype.UUID `json:"parentId"`
	AuthorID   *pgtype.UUID `json:"authorId"`
	Body       string       `json:"body"`
	CreatedAt  time.Time    `json:"createdAt"`
	EditedAt   *time.Time   `json:"editedAt"`
	ResolvedAt *time.Time   `json:"resolvedAt"`
	DeletedAt  *time.Time   `json:"deletedAt"`
}

// New is what a client sends to add a comment.
type New struct {
	ID       pgtype.UUID  `json:"id"`
	ParentID *pgtype.UUID `json:"parentId"`
	Body     *string      `json:"body"`
}

// Fields are what a client can edit. Pointers tell a JSON null from a value.
type Fields struct {
	Body     *string `json:"body"`
	Resolved *bool   `json:"resolved"`
}

// Page holds a task's comments, oldest first.
type Page struct {
	Comments []*Comment `json:"comments"`
	HasMore  bool       `json:"hasMore"`
}

func validBody(body *string) bool {
	return database.ValidText(body, maxBody) && strings.TrimSpace(*body) != ""
}
