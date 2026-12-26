// Package httpapi holds the features that have not moved into internal/modules yet. Add
// nothing here.
package httpapi

import (
	"github.com/Priyadharshan0903/Foglio/server/internal/database"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/changefeed"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/httpapi"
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
	validText    = database.ValidText
	optionalText = database.ValidOptionalText
	text         = database.Text
	textOrNil    = database.TextOrNil
	uuidValue    = database.UUID
	uuidOrNil    = database.UUIDOrNil
	timeOrNil    = database.TimeOrNil
)
