package logging

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/url"
	"strings"
	"syscall"
	"testing"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgtype"
)

func TestDescribe(t *testing.T) {
	_, encoding := pgtype.NewMap().Encode(pgtype.Int4OID, pgtype.BinaryFormatCode, "private", nil)
	if encoding == nil || !strings.Contains(encoding.Error(), "private") {
		t.Fatalf("this case needs a driver error that quotes the value, got %v", encoding)
	}
	_, connecting := pgconn.ParseConfig("postgres://private:private@localhost:port/foglio")
	refused := &net.OpError{Op: "dial", Err: syscall.ECONNREFUSED}
	for name, c := range map[string]struct {
		err  error
		want string
	}{
		"nothing":             {nil, "none"},
		"marked safe":         {Safe("too many repositories"), "too many repositories"},
		"steps":               {While("save", While("load task", pgx.ErrNoRows)), "save: load task: no rows"},
		"step inside a wrap":  {fmt.Errorf("private: %w", While("load task", pgx.ErrNoRows)), "load task: no rows"},
		"two errors":          {fmt.Errorf("%w: %w", errors.New("private"), Safe("known")), "known"},
		"plain":               {errors.New("private"), "*errors.errorString"},
		"wrapped by anything": {fmt.Errorf("private: %w", errors.New("private")), "*fmt.wrapError"},
		"timed out":           {While("list", context.DeadlineExceeded), "list: timed out"},
		"canceled":            {context.Canceled, "canceled"},
		"network":             {&url.Error{Op: "Get", URL: "https://private", Err: refused}, "network dial: connection refused"},
		"driver encoding":     {encoding, fmt.Sprintf("%T", encoding)},
		"connection string":   {connecting, fmt.Sprintf("%T", connecting)},
		"constraint": {&pgconn.PgError{Code: "23514", Message: `violates check constraint "title_length"`, Detail: "Failing row contains (private)."},
			`database error 23514: violates check constraint "title_length"`},
		"invalid value": {While("save", &pgconn.PgError{Code: "22P02", Message: `invalid input syntax for type uuid: "private"`}), "save: database error 22P02"},
		"raised":        {&pgconn.PgError{Code: "P0001", Message: "private"}, "database error P0001"},
	} {
		if got := Describe(c.err); got != c.want || strings.Contains(got, "private") {
			t.Errorf("%s: got %q, want %q", name, got, c.want)
		}
	}
}

func TestErrorsStillMatch(t *testing.T) {
	known := Safe("known")
	if err := While("save", fmt.Errorf("again: %w", known)); !errors.Is(err, known) || err.Error() != "save: again: known" {
		t.Fatalf("a wrapped error lost its identity or text: %v", err)
	}
	if errors.Is(Safe("known"), known) {
		t.Fatal("two errors with the same text are not the same error")
	}
}

func TestRequestID(t *testing.T) {
	var out bytes.Buffer
	ctx := WithRequestID(t.Context(), "abc")
	logger := New(&out)
	logger.InfoContext(ctx, "one")
	logger.With("module", "notes").InfoContext(ctx, "two")
	logger.InfoContext(t.Context(), "background")
	lines := json.NewDecoder(&out)
	for _, want := range []any{"abc", "abc", nil} {
		var line map[string]any
		if err := lines.Decode(&line); err != nil || line["request_id"] != want {
			t.Fatalf("got %v, want request_id %v: %v", line, want, err)
		}
	}
	if err := lines.Decode(new(any)); !errors.Is(err, io.EOF) {
		t.Fatalf("unexpected extra line: %v", err)
	}
}
