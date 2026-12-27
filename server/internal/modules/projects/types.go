package projects

import (
	"slices"
	"strings"
	"time"
	"unicode"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database"
	"github.com/jackc/pgx/v5/pgtype"
)

const maxDescription = 262_144

var statuses = []string{"backlog", "planned", "started", "paused", "completed", "canceled"}

// Fields are what a client can edit. Pointers tell a JSON null from a value.
type Fields struct {
	Name        *string      `json:"name"`
	Description *string      `json:"description"`
	Status      *string      `json:"status"`
	LeadID      *pgtype.UUID `json:"leadId"`
	StartOn     *pgtype.Date `json:"startOn"`
	TargetOn    *pgtype.Date `json:"targetOn"`
}

// clean trims the name, so two names cannot differ only in spaces.
func (f *Fields) clean() bool {
	if f.Name == nil || f.Status == nil {
		return false
	}
	*f.Name = strings.TrimSpace(*f.Name)
	return *f.Name != "" && database.ValidText(f.Name, 120) && !strings.ContainsFunc(*f.Name, unicode.IsControl) &&
		database.ValidText(f.Description, maxDescription) && slices.Contains(statuses, *f.Status) &&
		database.ValidOptionalDate(f.StartOn) && database.ValidOptionalDate(f.TargetOn)
}

type Project struct {
	ID pgtype.UUID `json:"id"`
	Fields
	TeamIDs   []pgtype.UUID `json:"teamIds"`
	CreatedAt time.Time     `json:"createdAt"`
	UpdatedAt time.Time     `json:"updatedAt"`
}
