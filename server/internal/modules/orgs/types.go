package orgs

import (
	"regexp"
	"strings"
	"time"
	"unicode"
	"unicode/utf8"

	"github.com/jackc/pgx/v5/pgtype"
)

var ticketKey = regexp.MustCompile(`^[A-Z][A-Z0-9]{0,11}$`)

type Organization struct {
	ID    pgtype.UUID `json:"id"`
	Name  string      `json:"name"`
	Role  string      `json:"role"`
	Teams []Team      `json:"teams"`
}

type Team struct {
	ID        pgtype.UUID `json:"id"`
	Name      string      `json:"name"`
	TicketKey string      `json:"ticketKey"`
}

// Memberships are the organizations and teams one person can open, and the team they just
// created or joined.
type Memberships struct {
	Organizations  []Organization `json:"organizations"`
	SelectedTeamID *pgtype.UUID   `json:"selectedTeamId,omitempty"`
}

type Member struct {
	UserID        pgtype.UUID `json:"userId"`
	Role          string      `json:"role"`
	JoinedAt      time.Time   `json:"joinedAt"`
	IsCurrentUser bool        `json:"isCurrentUser"`
	Name          string      `json:"name,omitempty"`
	Email         string      `json:"email,omitempty"`
}

type Profile struct {
	ID    pgtype.UUID `json:"id"`
	Name  string      `json:"name,omitempty"`
	Email string      `json:"email,omitempty"`
}

// NewTeam gets a free ticket key from its name when TicketKey is empty.
type NewTeam struct{ Name, TicketKey string }

func (t *NewTeam) clean() (valid bool) {
	t.Name, t.TicketKey = strings.TrimSpace(t.Name), strings.ToUpper(strings.TrimSpace(t.TicketKey))
	return validName(t.Name) && (t.TicketKey == "" || ticketKey.MatchString(t.TicketKey))
}

func validName(s string) bool {
	return s != "" && utf8.RuneCountInString(s) <= 120 && strings.IndexFunc(s, unicode.IsControl) == -1
}
