package database

import (
	"context"
	"log/slog"
	"time"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/logging"
	"github.com/jackc/pgx/v5/pgxpool"
)

const (
	delayCheckEvery = 5 * time.Minute
	// slowDelay is far above what a database in the same region needs. A save takes many
	// queries, one after another, and has to finish within five seconds.
	slowDelay = 50 * time.Millisecond
)

// WatchDelay logs how long the database takes to answer, and warns while it is slow, until
// ctx ends. The readiness check passes even when the database is too far away for saves.
func WatchDelay(ctx context.Context, pool *pgxpool.Pool, logger *slog.Logger) {
	ticker := time.NewTicker(delayCheckEvery)
	defer ticker.Stop()
	for first := true; ; first = false {
		delay, err := measureDelay(ctx, pool.Ping)
		if ctx.Err() == nil {
			logDelay(ctx, logger, delay, err, first)
		}
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
		}
	}
}

// measureDelay returns the fastest of three answers, so opening a connection or one busy
// moment does not count.
func measureDelay(ctx context.Context, ping func(context.Context) error) (time.Duration, error) {
	ctx, cancel := context.WithTimeout(ctx, 10*time.Second)
	defer cancel()
	var fastest time.Duration
	for i := range 3 {
		started := time.Now()
		if err := ping(ctx); err != nil {
			return 0, err
		}
		if took := time.Since(started); i == 0 || took < fastest {
			fastest = took
		}
	}
	return fastest, nil
}

func logDelay(ctx context.Context, logger *slog.Logger, delay time.Duration, err error, first bool) {
	switch {
	case err != nil:
		logger.WarnContext(ctx, "database delay could not be measured", logging.Cause(err))
	case delay >= slowDelay:
		logger.WarnContext(ctx, "database is slow to answer, so saves can time out. Check that it runs in the same region as this server", "ms", delay.Milliseconds())
	case first:
		logger.InfoContext(ctx, "database delay measured", "ms", delay.Milliseconds())
	}
}
