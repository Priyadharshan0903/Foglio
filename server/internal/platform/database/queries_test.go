package database_test

import (
	"errors"
	"strings"
	"testing"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/logging"
	"github.com/Priyadharshan0903/Foglio/server/internal/testkit"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgtype"
)

func TestFailedQueryIsNamed(t *testing.T) {
	ctx, pool := testkit.Database(t)
	q, id := database.New(pool), pgtype.UUID{Valid: true}
	_, one := q.GetUser(ctx, id)
	_, many := q.ListOrganizations(ctx, id)
	for name, err := range map[string]error{"GetUser": one, "ListOrganizations": many, "DeleteInstallation": q.DeleteInstallation(ctx, 1)} {
		if got := logging.Describe(err); !strings.HasPrefix(got, name+": database error 42P01") {
			t.Errorf("%s: got %q", name, got)
		}
	}
	if err := database.Migrate(ctx, pool); err != nil {
		t.Fatal(err)
	}
	if _, err := q.GetUser(ctx, id); !errors.Is(err, pgx.ErrNoRows) {
		t.Errorf("a missing row must still be recognized: %v", err)
	}
}
