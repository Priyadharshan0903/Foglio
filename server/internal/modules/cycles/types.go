package cycles

import (
	"strings"
	"unicode"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database"
	"github.com/jackc/pgx/v5/pgtype"
)

// Fields are what a client can edit. Pointers tell a JSON null from a value. Both dates are
// part of the cycle.
type Fields struct {
	Name     *string      `json:"name"`
	StartsOn *pgtype.Date `json:"startsOn"`
	EndsOn   *pgtype.Date `json:"endsOn"`
}

// Cycle does not say whether it is running, because that depends on the reader's time zone.
type Cycle struct {
	ID     pgtype.UUID `json:"id"`
	Number int32       `json:"number"`
	Fields
}

// clean trims the name and turns an empty one into none.
func (f *Fields) clean() bool {
	if f.Name != nil {
		if *f.Name = strings.TrimSpace(*f.Name); *f.Name == "" {
			f.Name = nil
		}
	}
	return (f.Name == nil || database.ValidText(f.Name, 80) && !strings.ContainsFunc(*f.Name, unicode.IsControl)) &&
		f.StartsOn != nil && database.ValidOptionalDate(f.StartsOn) && f.EndsOn != nil && database.ValidOptionalDate(f.EndsOn)
}
