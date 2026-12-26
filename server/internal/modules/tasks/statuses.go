package tasks

import (
	"context"
	"regexp"
	"slices"
	"strings"
	"unicode"
	"unicode/utf8"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/changefeed"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database/db"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/httpapi"
	"github.com/jackc/pgx/v5/pgtype"
)

// StatusKind marks a team's list of statuses in its changes. The item is the team, because
// the list is always sent as a whole.
const StatusKind = "status"

const maxStatuses = 20

var (
	errStatusName     = httpapi.NewError(409, "A status with this name already exists.")
	errStatusID       = httpapi.NewError(409, "This ID has already been used.")
	errTooManyStatus  = httpapi.NewError(409, "A team can have up to 20 statuses.")
	errStatusGone     = httpapi.NewError(404, "This status no longer exists.")
	errBuiltInStatus  = httpapi.NewError(400, "Built-in statuses can be renamed, but not deleted.")
	errStatusHasTasks = httpapi.NewError(409, "Choose another status for its tasks, including those in the trash.")

	statusID = regexp.MustCompile(`^[0-9A-Za-z_-]{1,80}$`)
	color    = regexp.MustCompile(`^#[0-9a-f]{6}$`)

	statusCategories = []string{"backlog", "todo", "inProgress", "done", "canceled"}
	// Apps from before editable statuses send only these four, so every team keeps them.
	builtInStatuses = []string{"backlog", "todo", "in_progress", "done"}
)

type Status struct {
	ID       string  `json:"id"`
	Name     string  `json:"name"`
	Category string  `json:"category"`
	Color    *string `json:"color"`
}

type StatusList struct {
	Statuses []Status `json:"statuses"`
}

// StatusFields are what can change about a status. Its category cannot, because that would
// complete or reopen every task in it.
type StatusFields struct {
	Name     *string `json:"name"`
	Color    *string `json:"color"`
	Position *int    `json:"position"`
}

func (s *Service) Statuses(ctx context.Context, team, user pgtype.UUID) (list StatusList, err error) {
	err = database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		if err := changefeed.RequireMember(ctx, q, team, user); err != nil {
			return err
		}
		list, err = listStatuses(ctx, q, team)
		return err
	})
	return list, err
}

func listStatuses(ctx context.Context, q *db.Queries, team pgtype.UUID) (StatusList, error) {
	rows, err := q.ListStatuses(ctx, team)
	list := StatusList{make([]Status, 0, len(rows))}
	for _, row := range rows {
		list.Statuses = append(list.Statuses, Status{row.ID, row.Name, row.Category, database.TextOrNil(row.Color)})
	}
	return list, err
}

// LoadStatuses finds the statuses for the team's changes.
func LoadStatuses(ctx context.Context, q *db.Queries, team pgtype.UUID, _ []pgtype.UUID) (map[pgtype.UUID]*StatusList, error) {
	list, err := listStatuses(ctx, q, team)
	return map[pgtype.UUID]*StatusList{team: &list}, err
}

func (l StatusList) find(id string) int {
	return slices.IndexFunc(l.Statuses, func(s Status) bool { return s.ID == id })
}

func (l StatusList) hasName(name, except string) bool {
	return slices.ContainsFunc(l.Statuses, func(s Status) bool { return s.ID != except && strings.EqualFold(s.Name, name) })
}

// editStatuses runs edit for an owner or admin, unless this operation was saved before, and
// returns the list as it is afterwards.
func (s *Service) editStatuses(ctx context.Context, op changefeed.Operation, edit func(context.Context, changefeed.Write, StatusList) error) (list StatusList, err error) {
	err = database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		w, replayed, err := changefeed.Begin(ctx, q, op)
		if err != nil {
			return err
		}
		if err := changefeed.RequireManager(ctx, q, op.Team, op.Actor); err != nil {
			return err
		}
		if list, err = listStatuses(ctx, q, op.Team); err != nil || replayed {
			return err
		}
		if err := edit(ctx, w, list); err != nil {
			if database.IsDuplicate(err) {
				return errStatusName
			}
			return err
		}
		if list, err = listStatuses(ctx, q, op.Team); err != nil {
			return err
		}
		return w.Record(ctx)
	})
	return list, err
}

// AddStatus puts the new status after the others of its kind.
func (s *Service) AddStatus(ctx context.Context, op changefeed.Operation, status Status) (StatusList, error) {
	if !statusID.MatchString(status.ID) || !cleanName(&status.Name) || !cleanColor(status.Color) || !slices.Contains(statusCategories, status.Category) {
		return StatusList{}, httpapi.BadInput
	}
	return s.editStatuses(ctx, op, func(ctx context.Context, w changefeed.Write, list StatusList) error {
		switch {
		case list.find(status.ID) >= 0:
			return errStatusID
		case list.hasName(status.Name, ""):
			return errStatusName
		case len(list.Statuses) >= maxStatuses:
			return errTooManyStatus
		}
		position := len(list.Statuses)
		for i, other := range list.Statuses {
			if other.Category == status.Category {
				position = i + 1
			}
		}
		if err := w.Queries.AddStatus(ctx, db.AddStatusParams{TeamID: w.Team, ID: status.ID, Name: status.Name, Category: status.Category,
			Color: database.Text(status.Color)}); err != nil {
			return err
		}
		return orderStatuses(ctx, w, slices.Insert(list.Statuses, position, status))
	})
}

func (s *Service) EditStatus(ctx context.Context, op changefeed.Operation, id string, edit func(*StatusFields) error) (StatusList, error) {
	return s.editStatuses(ctx, op, func(ctx context.Context, w changefeed.Write, list StatusList) error {
		position := list.find(id)
		if position < 0 {
			return errStatusGone
		}
		status, from := list.Statuses[position], position
		f := StatusFields{&status.Name, status.Color, &position}
		if err := edit(&f); err != nil {
			return err
		}
		if f.Name == nil || !cleanName(f.Name) || !cleanColor(f.Color) || f.Position == nil || *f.Position < 0 || *f.Position >= len(list.Statuses) {
			return httpapi.BadInput
		}
		if list.hasName(*f.Name, id) {
			return errStatusName
		}
		if err := w.Queries.UpdateStatus(ctx, db.UpdateStatusParams{TeamID: w.Team, ID: id, Name: *f.Name, Color: database.Text(f.Color)}); err != nil {
			return err
		}
		return orderStatuses(ctx, w, slices.Insert(slices.Delete(list.Statuses, from, from+1), *f.Position, status))
	})
}

func orderStatuses(ctx context.Context, w changefeed.Write, statuses []Status) error {
	ids := make([]string, 0, len(statuses))
	for _, status := range statuses {
		ids = append(ids, status.ID)
	}
	return w.Queries.OrderStatuses(ctx, db.OrderStatusesParams{TeamID: w.Team, Ids: ids})
}

// DeleteStatus moves the status's tasks first. Each of them is sent again and keeps the move
// in its history.
func (s *Service) DeleteStatus(ctx context.Context, op changefeed.Operation, id, moveTo string) error {
	if slices.Contains(builtInStatuses, id) {
		return errBuiltInStatus
	}
	_, err := s.editStatuses(ctx, op, func(ctx context.Context, w changefeed.Write, list StatusList) error {
		from, to := list.find(id), list.find(moveTo)
		if from < 0 {
			return errStatusGone
		}
		if moveTo == id || (moveTo != "" && to < 0) {
			return httpapi.BadInput
		}
		if moveTo != "" {
			if err := moveTasks(ctx, w, list.Statuses[from], list.Statuses[to]); err != nil {
				return err
			}
			return w.Queries.DeleteStatus(ctx, db.DeleteStatusParams{TeamID: w.Team, ID: id})
		}
		used, err := w.Queries.StatusHasTasks(ctx, db.StatusHasTasksParams{TeamID: w.Team, StatusID: id})
		if err != nil {
			return err
		}
		if used {
			return errStatusHasTasks
		}
		return w.Queries.DeleteStatus(ctx, db.DeleteStatusParams{TeamID: w.Team, ID: id})
	})
	return err
}

func moveTasks(ctx context.Context, w changefeed.Write, from, to Status) error {
	ids, err := w.Queries.MoveStatusTasks(ctx, db.MoveStatusTasksParams{TeamID: w.Team, NewStatus: to.ID, OldStatus: from.ID})
	if err != nil {
		return err
	}
	changes, err := changefeed.RecordItems(ctx, w.Queries, w.Team, w.Actor, Kind, ids)
	if err != nil {
		return err
	}
	numbers := make([]int64, 0, len(changes))
	for _, change := range changes {
		numbers = append(numbers, change)
	}
	before, err := encode(pastStatus{from.ID, from.Name})
	if err != nil {
		return err
	}
	after, err := encode(pastStatus{to.ID, to.Name})
	if err != nil {
		return err
	}
	return w.Queries.AddEventToTasks(ctx, db.AddEventToTasksParams{TeamID: w.Team, Seqs: numbers, Field: "status", OldValue: before, NewValue: after})
}

// cleanName trims the name and refuses one that is empty, longer than 80 characters or more
// than one line.
func cleanName(name *string) bool {
	*name = strings.TrimSpace(*name)
	return *name != "" && utf8.RuneCountInString(*name) <= 80 && !strings.ContainsFunc(*name, unicode.IsControl)
}

func cleanColor(value *string) bool {
	if value == nil {
		return true
	}
	*value = strings.ToLower(*value)
	return color.MatchString(*value)
}
