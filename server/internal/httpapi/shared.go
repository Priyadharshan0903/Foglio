// Package httpapi holds the features that have not moved into internal/modules yet. Add
// nothing here.
package httpapi

import (
	"errors"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/changefeed"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/httpapi"
	"github.com/jackc/pgx/v5"
)

type apiError = httpapi.Error

// The old names for what is now shared. This file goes away with the last feature.
var (
	newError     = httpapi.NewError
	writeError   = httpapi.WriteError
	read         = httpapi.Read
	badInput     = httpapi.BadInput
	forbidden    = httpapi.Forbidden
	noTeamAccess = changefeed.ErrNoTeamAccess
	itemGone     = changefeed.ErrItemGone
)

func orNotFound(err error, problem *apiError) error {
	if errors.Is(err, pgx.ErrNoRows) {
		return problem
	}
	return err
}
