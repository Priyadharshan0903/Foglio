package database

import (
	"context"

	"github.com/jackc/pgx/v5/pgxpool"
)

// MigrateTo moves a test schema up or down to one version.
func MigrateTo(ctx context.Context, pool *pgxpool.Pool, version int64) error {
	provider, closeConn, err := newProvider(pool)
	if err != nil {
		return err
	}
	defer closeConn()
	current, err := provider.GetDBVersion(ctx)
	if err != nil {
		return err
	}
	if current > version {
		_, err = provider.DownTo(ctx, version)
	} else {
		_, err = provider.UpTo(ctx, version)
	}
	return err
}
