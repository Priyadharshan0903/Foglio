package database

import (
	"context"
	"time"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database/db"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

// Transaction saves everything do changed, or nothing if it fails. It ends after five
// seconds, because others may be waiting for its locks. Never call another service in it.
func Transaction(ctx context.Context, pool *pgxpool.Pool, do func(context.Context, *db.Queries) error) error {
	ctx, cancel := context.WithTimeout(ctx, 5*time.Second)
	defer cancel()
	return pgx.BeginFunc(ctx, pool, func(tx pgx.Tx) error { return do(ctx, db.New(tx)) })
}
