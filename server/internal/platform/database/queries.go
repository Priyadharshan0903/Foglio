package database

import (
	"context"
	"strings"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database/db"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/logging"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
)

// New runs the generated queries. An error starts with the name of the query that failed,
// because one request runs several and the log has to show which one it was.
func New(conn db.DBTX) *db.Queries { return db.New(named{conn}) }

type named struct{ conn db.DBTX }

func (n named) Exec(ctx context.Context, sql string, args ...any) (pgconn.CommandTag, error) {
	tag, err := n.conn.Exec(ctx, sql, args...)
	return tag, during(sql, err)
}

func (n named) Query(ctx context.Context, sql string, args ...any) (pgx.Rows, error) {
	rows, err := n.conn.Query(ctx, sql, args...)
	return namedRows{rows, sql}, during(sql, err)
}

func (n named) QueryRow(ctx context.Context, sql string, args ...any) pgx.Row {
	return namedRow{n.conn.QueryRow(ctx, sql, args...), sql}
}

type namedRows struct {
	pgx.Rows
	sql string
}

func (r namedRows) Err() error             { return during(r.sql, r.Rows.Err()) }
func (r namedRows) Scan(dest ...any) error { return during(r.sql, r.Rows.Scan(dest...)) }

type namedRow struct {
	row pgx.Row
	sql string
}

func (r namedRow) Scan(dest ...any) error { return during(r.sql, r.row.Scan(dest...)) }

// during relies on the comment that sqlc puts first in every query, such as
// "-- name: ListNotes :many".
func during(sql string, err error) error {
	if err == nil {
		return nil
	}
	name, ok := strings.CutPrefix(sql, "-- name: ")
	if !ok {
		return err
	}
	name, _, _ = strings.Cut(name, " ")
	return logging.While(name, err)
}
