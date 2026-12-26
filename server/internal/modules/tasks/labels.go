package tasks

import (
	"context"
	"slices"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/changefeed"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database/db"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/httpapi"
	"github.com/jackc/pgx/v5/pgtype"
)

// LabelKind marks a label in the team's changes.
const LabelKind = "label"

var errLabelName = httpapi.NewError(409, "A label with this name already exists.")

type Label struct {
	ID pgtype.UUID `json:"id"`
	LabelFields
}

type LabelFields struct {
	Name  *string `json:"name"`
	Color *string `json:"color"`
}

func (f *LabelFields) clean() bool { return f.Name != nil && cleanName(f.Name) && cleanColor(f.Color) }

func (s *Service) Labels(ctx context.Context, team, user pgtype.UUID) (labels []Label, err error) {
	err = database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		if err := changefeed.RequireMember(ctx, q, team, user); err != nil {
			return err
		}
		rows, err := q.ListLabels(ctx, team)
		labels = make([]Label, 0, len(rows))
		for _, row := range rows {
			labels = append(labels, Label{row.ID, LabelFields{&row.Name, database.TextOrNil(row.Color)}})
		}
		return err
	})
	return labels, err
}

// LoadLabels finds labels for the team's changes. A deleted one is missing.
func LoadLabels(ctx context.Context, q *db.Queries, team pgtype.UUID, ids []pgtype.UUID) (map[pgtype.UUID]*Label, error) {
	rows, err := q.GetLabels(ctx, db.GetLabelsParams{TeamID: team, Ids: ids})
	labels := make(map[pgtype.UUID]*Label, len(rows))
	for _, row := range rows {
		labels[row.ID] = &Label{row.ID, LabelFields{&row.Name, database.TextOrNil(row.Color)}}
	}
	return labels, err
}

func findLabel(ctx context.Context, w changefeed.Write) (*Label, error) {
	labels, err := LoadLabels(ctx, w.Queries, w.Team, []pgtype.UUID{w.Item})
	if err == nil && labels[w.Item] == nil {
		return nil, changefeed.ErrItemGone
	}
	return labels[w.Item], err
}

func (s *Service) AddLabel(ctx context.Context, op changefeed.Operation, f LabelFields) (*Label, error) {
	if !f.clean() {
		return nil, httpapi.BadInput
	}
	return s.saveLabel(ctx, op, func(ctx context.Context, w changefeed.Write) error {
		if err := w.CheckNew(ctx); err != nil {
			return err
		}
		return w.Queries.AddLabel(ctx, db.AddLabelParams{TeamID: w.Team, ID: w.Item, Name: *f.Name, Color: database.Text(f.Color)})
	})
}

// EditLabel sends every task with the label again when its name changes, because a task
// carries the names.
func (s *Service) EditLabel(ctx context.Context, op changefeed.Operation, edit func(*LabelFields) error) (*Label, error) {
	return s.saveLabel(ctx, op, func(ctx context.Context, w changefeed.Write) error {
		label, err := findLabel(ctx, w)
		if err != nil {
			return err
		}
		f, name := label.LabelFields, *label.Name
		if err := edit(&f); err != nil {
			return err
		}
		if !f.clean() {
			return httpapi.BadInput
		}
		if err := w.Queries.UpdateLabel(ctx, db.UpdateLabelParams{TeamID: w.Team, ID: w.Item, Name: *f.Name, Color: database.Text(f.Color)}); err != nil {
			return err
		}
		if *f.Name == name {
			return nil
		}
		return recordLabeledTasks(ctx, w)
	})
}

func (s *Service) saveLabel(ctx context.Context, op changefeed.Operation, save func(context.Context, changefeed.Write) error) (label *Label, err error) {
	err = database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		w, replayed, err := changefeed.Begin(ctx, q, op)
		if err != nil {
			return err
		}
		if !replayed {
			if err := save(ctx, w); err != nil {
				if database.IsDuplicate(err) {
					return errLabelName
				}
				return err
			}
			if err := w.Record(ctx); err != nil {
				return err
			}
		}
		label, err = findLabel(ctx, w)
		return err
	})
	return label, err
}

func (s *Service) DeleteLabel(ctx context.Context, op changefeed.Operation) error {
	return database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		w, replayed, err := changefeed.Begin(ctx, q, op)
		if err != nil || replayed {
			return err
		}
		if _, err := findLabel(ctx, w); err != nil {
			return err
		}
		if err := recordLabeledTasks(ctx, w); err != nil {
			return err
		}
		if err := q.DeleteLabel(ctx, db.DeleteLabelParams{TeamID: w.Team, ID: w.Item}); err != nil {
			return err
		}
		return w.Record(ctx)
	})
}

func recordLabeledTasks(ctx context.Context, w changefeed.Write) error {
	ids, err := w.Queries.ListLabeledTasks(ctx, db.ListLabeledTasksParams{TeamID: w.Team, LabelID: w.Item})
	if err != nil {
		return err
	}
	return RecordChanges(ctx, w.Queries, w.Team, w.Actor, ids)
}

// saveLabels finds a task's labels by name and creates the ones that do not exist, because an
// app that knows only names has no other way to add one.
func saveLabels(ctx context.Context, w changefeed.Write, before, names []string) error {
	if slices.Equal(before, names) {
		return nil
	}
	added, err := w.Queries.AddMissingLabels(ctx, db.AddMissingLabelsParams{TeamID: w.Team, Names: names})
	if err != nil {
		return err
	}
	if _, err := changefeed.RecordItems(ctx, w.Queries, w.Team, w.Actor, LabelKind, added); err != nil {
		return err
	}
	if err := w.Queries.ClearTaskLabels(ctx, db.ClearTaskLabelsParams{TeamID: w.Team, TaskID: w.Item}); err != nil {
		return err
	}
	return w.Queries.SetTaskLabels(ctx, db.SetTaskLabelsParams{TeamID: w.Team, TaskID: w.Item, Names: names})
}
