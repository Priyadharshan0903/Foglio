package database

import (
	"errors"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgtype"
)

// ValidText also rejects NUL, which JSON allows and PostgreSQL text does not.
func ValidText(s *string, limit int) bool {
	return s != nil && utf8.RuneCountInString(*s) <= limit && !strings.ContainsRune(*s, 0)
}

func ValidOptionalText(s *string, limit int) bool { return s == nil || ValidText(s, limit) }

// ValidOptionalTime rejects years that PostgreSQL can hold and JSON cannot. Saved times are
// sent in UTC, so that is the year that counts.
func ValidOptionalTime(t *time.Time) bool {
	return t == nil || (t.UTC().Year() >= 0 && t.UTC().Year() <= 9999)
}

// ValidOptionalDate rejects the infinite dates that PostgreSQL also accepts.
func ValidOptionalDate(d *pgtype.Date) bool {
	return d == nil || (d.Valid && d.InfinityModifier == pgtype.Finite && d.Time.Year() >= 0 && d.Time.Year() <= 9999)
}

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

func Time(t *time.Time) pgtype.Timestamptz {
	if t == nil {
		return pgtype.Timestamptz{}
	}
	return pgtype.Timestamptz{Time: *t, Valid: true}
}

func Date(d *pgtype.Date) pgtype.Date {
	if d == nil {
		return pgtype.Date{}
	}
	return *d
}

func DateOrNil(d pgtype.Date) *pgtype.Date {
	if !d.Valid {
		return nil
	}
	return &d
}

func Int(n *int32) pgtype.Int4 {
	if n == nil {
		return pgtype.Int4{}
	}
	return pgtype.Int4{Int32: *n, Valid: true}
}

func BigInt(n *int64) pgtype.Int8 {
	if n == nil {
		return pgtype.Int8{}
	}
	return pgtype.Int8{Int64: *n, Valid: true}
}

// IsInvalidReference is true when a row names another one that does not exist, or breaks a
// CHECK such as a task being its own parent.
func IsInvalidReference(err error) bool {
	var failed *pgconn.PgError
	return errors.As(err, &failed) && (failed.Code == "23503" || failed.Code == "23514")
}

// IsDuplicate is true when a row breaks a UNIQUE rule.
func IsDuplicate(err error) bool {
	var failed *pgconn.PgError
	return errors.As(err, &failed) && failed.Code == "23505"
}
