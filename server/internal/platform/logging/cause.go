package logging

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"net"
	"slices"
	"syscall"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
)

type safeError struct{ text string }

func (e *safeError) Error() string    { return e.text }
func (e *safeError) SafeText() string { return e.text }

// Safe is errors.New for text that holds nothing private, so the log can show it.
func Safe(text string) error { return &safeError{text} }

type step struct {
	doing string
	err   error
}

func (s *step) Error() string { return s.doing + ": " + s.err.Error() }
func (s *step) Unwrap() error { return s.err }

// While says what was being done when err happened, in words the log can show. Text added
// with fmt.Errorf is left out of the log, because libraries use it to quote values.
func While(doing string, err error) error { return &step{doing, err} }

// Cause is the log field that says why something failed.
func Cause(err error) slog.Attr { return slog.String("cause", Describe(err)) }

// Describe explains an error without its private parts. An error from a driver or a parser
// can quote a title, a note or a connection string, so it shows only text that our own code
// marked as safe and facts that never hold a value. Of anything else it gives the type.
func Describe(err error) string {
	if err == nil {
		return "none"
	}
	doing := ""
	for next := err; next != nil; next = errors.Unwrap(next) {
		if s, ok := next.(*step); ok { //nolint:errorlint // The loop does the unwrapping.
			doing += s.doing + ": "
			err = s.err
		}
	}
	return doing + reason(err)
}

func reason(err error) string {
	var (
		safe     interface{ SafeText() string }
		database *pgconn.PgError
		network  *net.OpError
		number   syscall.Errno
	)
	switch {
	case errors.As(err, &safe):
		return safe.SafeText()
	case errors.As(err, &database):
		return describeDatabase(database)
	case errors.Is(err, pgx.ErrNoRows):
		return "no rows"
	case errors.Is(err, context.DeadlineExceeded):
		return "timed out"
	case errors.Is(err, context.Canceled):
		return "canceled"
	case errors.As(err, &network):
		if errors.As(err, &number) {
			return "network " + network.Op + ": " + number.Error()
		}
		return "network " + network.Op + " failed"
	}
	return fmt.Sprintf("%T", err)
}

// The classes of PostgreSQL error whose message names only tables, columns and limits.
// Class 22, invalid data, quotes the value. The detail of any class can hold a whole row.
var quotesNoValues = []string{"08", "23", "40", "42", "53", "55", "57"}

func describeDatabase(err *pgconn.PgError) string {
	text := "database error " + err.Code
	if len(err.Code) == 5 && slices.Contains(quotesNoValues, err.Code[:2]) {
		return text + ": " + err.Message
	}
	return text
}
