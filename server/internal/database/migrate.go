// Package database embeds the same migrations used by local development and CI.
package database

import (
	"context"
	"embed"
	"io/fs"

	"github.com/jackc/pgx/v5/pgxpool"
	"github.com/jackc/pgx/v5/stdlib"
	"github.com/pressly/goose/v3"
	"github.com/pressly/goose/v3/lock"
)

//go:embed migrations/*.sql
var migrations embed.FS

// Migrate is called by a separate job. The HTTP process needs no DDL rights.
func Migrate(ctx context.Context, pool *pgxpool.Pool) error {
	provider, closeConn, err := newProvider(pool)
	if err != nil {
		return err
	}
	defer closeConn()
	_, err = provider.Up(ctx)
	return err
}

func newProvider(pool *pgxpool.Pool) (*goose.Provider, func(), error) {
	files, err := fs.Sub(migrations, "migrations")
	if err != nil {
		return nil, nil, err
	}
	locker, err := lock.NewPostgresSessionLocker()
	if err != nil {
		return nil, nil, err
	}
	conn := stdlib.OpenDBFromPool(pool)
	provider, err := goose.NewProvider(goose.DialectPostgres, conn, files, goose.WithSessionLocker(locker))
	if err != nil {
		conn.Close()
		return nil, nil, err
	}
	return provider, func() { conn.Close() }, nil
}
