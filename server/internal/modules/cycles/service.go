// Package cycles holds the weeks of work a team plans, which many teams call sprints.
package cycles

import (
	"context"

	"github.com/Priyadharshan0903/Foglio/server/internal/modules/tasks"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/changefeed"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database/db"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/httpapi"
	"github.com/jackc/pgx/v5/pgtype"
	"github.com/jackc/pgx/v5/pgxpool"
)

// Kind marks a cycle in the team's changes.
const Kind = "cycle"

var (
	errDates   = httpapi.NewError(400, "A cycle can’t end before it starts.")
	errOverlap = httpapi.NewError(409, "These dates overlap another cycle.")
)

type Service struct{ pool *pgxpool.Pool }

func NewService(pool *pgxpool.Pool) *Service { return &Service{pool} }

func (s *Service) List(ctx context.Context, team, user pgtype.UUID) (cycles []Cycle, err error) {
	err = database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		if err := changefeed.RequireMember(ctx, q, team, user); err != nil {
			return err
		}
		rows, err := q.ListCycles(ctx, team)
		cycles = make([]Cycle, 0, len(rows))
		for _, row := range rows {
			cycles = append(cycles, fromRow(db.GetCyclesRow(row)))
		}
		return err
	})
	return cycles, err
}

func fromRow(row db.GetCyclesRow) Cycle {
	return Cycle{row.ID, row.Number, Fields{database.TextOrNil(row.Name), &row.StartsOn, &row.EndsOn}}
}

// Load finds cycles for the team's changes. A deleted one is missing.
func Load(ctx context.Context, q *db.Queries, team pgtype.UUID, ids []pgtype.UUID) (map[pgtype.UUID]*Cycle, error) {
	rows, err := q.GetCycles(ctx, db.GetCyclesParams{TeamID: team, Ids: ids})
	cycles := make(map[pgtype.UUID]*Cycle, len(rows))
	for _, row := range rows {
		cycle := fromRow(row)
		cycles[row.ID] = &cycle
	}
	return cycles, err
}

func find(ctx context.Context, w changefeed.Write) (*Cycle, error) {
	cycles, err := Load(ctx, w.Queries, w.Team, []pgtype.UUID{w.Item})
	if err == nil && cycles[w.Item] == nil {
		return nil, changefeed.ErrItemGone
	}
	return cycles[w.Item], err
}

func (s *Service) Create(ctx context.Context, op changefeed.Operation, f Fields) (*Cycle, error) {
	return s.save(ctx, op, func(ctx context.Context, w changefeed.Write) error {
		if err := w.CheckNew(ctx); err != nil {
			return err
		}
		if err := check(ctx, w, &f); err != nil {
			return err
		}
		return w.Queries.AddCycle(ctx, db.AddCycleParams{TeamID: w.Team, ID: w.Item, Name: database.Text(f.Name), StartsOn: *f.StartsOn, EndsOn: *f.EndsOn})
	})
}

func (s *Service) Update(ctx context.Context, op changefeed.Operation, edit func(*Fields) error) (*Cycle, error) {
	return s.save(ctx, op, func(ctx context.Context, w changefeed.Write) error {
		cycle, err := find(ctx, w)
		if err != nil {
			return err
		}
		f := cycle.Fields
		if err := edit(&f); err != nil {
			return err
		}
		if err := check(ctx, w, &f); err != nil {
			return err
		}
		return w.Queries.UpdateCycle(ctx, db.UpdateCycleParams{TeamID: w.Team, ID: w.Item, Name: database.Text(f.Name), StartsOn: *f.StartsOn, EndsOn: *f.EndsOn})
	})
}

// check needs the team's lock, so two people cannot add overlapping cycles at once.
func check(ctx context.Context, w changefeed.Write, f *Fields) error {
	if !f.clean() {
		return httpapi.BadInput
	}
	if f.EndsOn.Time.Before(f.StartsOn.Time) {
		return errDates
	}
	overlaps, err := w.Queries.HasOverlappingCycle(ctx, db.HasOverlappingCycleParams{TeamID: w.Team, ID: w.Item, StartsOn: *f.StartsOn, EndsOn: *f.EndsOn})
	if err == nil && overlaps {
		return errOverlap
	}
	return err
}

func (s *Service) save(ctx context.Context, op changefeed.Operation, change func(context.Context, changefeed.Write) error) (cycle *Cycle, err error) {
	err = database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		w, replayed, err := changefeed.Begin(ctx, q, op)
		if err != nil {
			return err
		}
		if !replayed {
			if err := change(ctx, w); err != nil {
				return err
			}
			if err := w.Record(ctx); err != nil {
				return err
			}
		}
		cycle, err = find(ctx, w)
		return err
	})
	return cycle, err
}

// Delete is for an owner or admin. The tasks stay, without a cycle.
func (s *Service) Delete(ctx context.Context, op changefeed.Operation) error {
	return database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		w, replayed, err := changefeed.Begin(ctx, q, op)
		if err != nil || replayed {
			return err
		}
		if err := changefeed.RequireManager(ctx, q, w.Team, w.Actor); err != nil {
			return err
		}
		if _, err := find(ctx, w); err != nil {
			return err
		}
		ids, err := q.ListCycleTasks(ctx, db.ListCycleTasksParams{TeamID: w.Team, CycleID: w.Item})
		if err != nil {
			return err
		}
		if err := tasks.RecordChanges(ctx, q, w.Team, w.Actor, ids); err != nil {
			return err
		}
		if err := q.DeleteCycle(ctx, db.DeleteCycleParams{TeamID: w.Team, ID: w.Item}); err != nil {
			return err
		}
		return w.Record(ctx)
	})
}
