package database

import (
	"strings"
	"time"
	"unicode/utf8"

	"github.com/jackc/pgx/v5/pgtype"
)

// ValidText also rejects NUL, which JSON allows and PostgreSQL text does not.
func ValidText(s *string, limit int) bool {
	return s != nil && utf8.RuneCountInString(*s) <= limit && !strings.ContainsRune(*s, 0)
}

func ValidOptionalText(s *string, limit int) bool { return s == nil || ValidText(s, limit) }

func Text(s *string) pgtype.Text {
	if s == nil {
		return pgtype.Text{}
	}
	return pgtype.Text{String: *s, Valid: true}
}

func TextOrNil(t pgtype.Text) *string {
	if !t.Valid {
		return nil
	}
	return &t.String
}

func UUID(id *pgtype.UUID) pgtype.UUID {
	if id == nil {
		return pgtype.UUID{}
	}
	return *id
}

func UUIDOrNil(id pgtype.UUID) *pgtype.UUID {
	if !id.Valid {
		return nil
	}
	return &id
}

func TimeOrNil(t pgtype.Timestamptz) *time.Time {
	if !t.Valid {
		return nil
	}
	utc := t.Time.UTC()
	return &utc
}
