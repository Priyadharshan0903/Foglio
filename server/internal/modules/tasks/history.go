package tasks

import (
	"context"
	"encoding/json"
	"reflect"
	"slices"
	"time"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/changefeed"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database/db"
	"github.com/jackc/pgx/v5/pgtype"
)

const historyPage = 50

// History is one page of what happened to a task, newest first.
type History struct {
	Entries []HistoryEntry `json:"history"`
	HasMore bool           `json:"hasMore"`
}

// HistoryEntry is one edit, or the creation. Changes holds the saved events as they are.
type HistoryEntry struct {
	Seq        int64           `json:"seq"`
	Action     string          `json:"action"`
	ActorID    *pgtype.UUID    `json:"actorId"`
	OccurredAt time.Time       `json:"occurredAt"`
	Changes    json.RawMessage `json:"changes"`
}

func (s *Service) History(ctx context.Context, team, user, task pgtype.UUID, before *int64) (page History, err error) {
	err = database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		if err := changefeed.RequireMember(ctx, q, team, user); err != nil {
			return err
		}
		exists, err := q.TaskExists(ctx, db.TaskExistsParams{TeamID: team, ID: task})
		if err != nil {
			return err
		}
		if !exists {
			return changefeed.ErrItemGone
		}
		rows, err := q.ListTaskHistory(ctx, db.ListTaskHistoryParams{TeamID: team, TaskID: task, Before: database.BigInt(before), PageSize: historyPage + 1})
		if err != nil {
			return err
		}
		page = History{Entries: []HistoryEntry{}, HasMore: len(rows) > historyPage}
		for _, row := range rows[:min(len(rows), historyPage)] {
			action := "edited"
			if row.Created {
				action = "created"
			}
			page.Entries = append(page.Entries, HistoryEntry{row.Seq, action, database.UUIDOrNil(row.ActorID), row.OccurredAt.Time.UTC(), row.Events})
		}
		return nil
	})
	return page, err
}

// snapshot is what history compares. Rank is missing, because moving a card within a
// column is not worth showing.
type snapshot struct {
	plain              map[string]any
	descriptionVersion int64
	status             string
	parent             []pgtype.UUID
	links              links
	labels             []string
	project            pgtype.Text
	cycle              []pgtype.UUID
	assignee           pgtype.UUID
}

// takeSnapshot copies the values, because an edit writes through the pointers in Fields.
// The labels in plain are sorted, so a different order is not a change.
func takeSnapshot(t *Task) snapshot {
	labels := append([]string{}, t.Labels...)
	slices.Sort(labels)
	s := snapshot{descriptionVersion: t.descriptionVersion, status: *t.StatusID, links: links{}, labels: slices.Clone(t.Labels), project: database.Text(t.Project), assignee: database.UUID(t.AssigneeID), plain: map[string]any{
		"title": *t.Title, "type": *t.Type, "priority": *t.Priority, "project": valueOrNil(t.Project), "assignee": valueOrNil(t.AssigneeID),
		"labels": labels, "dueAt": valueOrNil(t.DueAt), "dueOn": valueOrNil(t.DueOn), "estimate": valueOrNil(t.Estimate),
	}}
	for kind, ids := range t.links() {
		s.links[kind] = slices.Clone(ids)
	}
	if t.CycleID != nil {
		s.cycle = []pgtype.UUID{*t.CycleID}
	}
	if t.ParentID != nil {
		s.parent = []pgtype.UUID{*t.ParentID}
	}
	return s
}

func valueOrNil[T any](p *T) any {
	if p == nil {
		return nil
	}
	return *p
}

// events are the rows to save, one for each field that changed.
type events struct {
	fields               []string
	oldValues, newValues [][]byte
}

func (e *events) add(field string, before, after any) error {
	oldValue, err := encode(before)
	if err != nil {
		return err
	}
	newValue, err := encode(after)
	if err != nil {
		return err
	}
	e.fields, e.oldValues, e.newValues = append(e.fields, field), append(e.oldValues, oldValue), append(e.newValues, newValue)
	return nil
}

// encode leaves a missing value as NULL instead of a JSON null.
func encode(value any) ([]byte, error) {
	if value == nil {
		return nil, nil
	}
	return json.Marshal(value)
}

func saveHistory(ctx context.Context, w changefeed.Write, change int64, before, after snapshot) error {
	var e events
	for field, old := range before.plain {
		if !reflect.DeepEqual(old, after.plain[field]) {
			if err := e.add(field, old, after.plain[field]); err != nil {
				return err
			}
		}
	}
	if before.descriptionVersion != after.descriptionVersion {
		if err := e.add("description", nil, nil); err != nil {
			return err
		}
	}
	if before.status != after.status {
		if err := addStatus(ctx, w, &e, before.status, after.status); err != nil {
			return err
		}
	}
	if !slices.Equal(before.cycle, after.cycle) {
		if err := addCycle(ctx, w, &e, before.cycle, after.cycle); err != nil {
			return err
		}
	}
	if err := addRelations(ctx, w, &e, before, after); err != nil {
		return err
	}
	return e.save(ctx, w, change)
}

func (e *events) save(ctx context.Context, w changefeed.Write, change int64) error {
	if len(e.fields) == 0 {
		return nil
	}
	return w.Queries.AddTaskEvents(ctx, db.AddTaskEventsParams{TeamID: w.Team, Seq: change, Fields: e.fields, OldValues: e.oldValues, NewValues: e.newValues})
}

// pastStatus keeps the name, because a status can be renamed or deleted later.
type pastStatus struct {
	ID   string `json:"id"`
	Name string `json:"name"`
}

func addStatus(ctx context.Context, w changefeed.Write, e *events, before, after string) error {
	rows, err := w.Queries.ListStatuses(ctx, w.Team)
	if err != nil {
		return err
	}
	from, to := pastStatus{ID: before}, pastStatus{ID: after}
	for _, row := range rows {
		switch row.ID {
		case before:
			from.Name = row.Name
		case after:
			to.Name = row.Name
		}
	}
	return e.add("status", from, to)
}

// addCycle keeps the number and name, because a cycle can be deleted later.
func addCycle(ctx context.Context, w changefeed.Write, e *events, before, after []pgtype.UUID) error {
	type pastCycle struct {
		ID     pgtype.UUID `json:"id"`
		Number int32       `json:"number"`
		Name   *string     `json:"name"`
	}
	rows, err := w.Queries.GetCycles(ctx, db.GetCyclesParams{TeamID: w.Team, Ids: slices.Concat(before, after)})
	if err != nil {
		return err
	}
	var from, to any
	for _, row := range rows {
		cycle := pastCycle{row.ID, row.Number, database.TextOrNil(row.Name)}
		if slices.Contains(before, row.ID) {
			from = cycle
		} else {
			to = cycle
		}
	}
	return e.add("cycle", from, to)
}

// addRelations keeps the ticket numbers, because a parent or related task can be deleted later.
func addRelations(ctx context.Context, w changefeed.Write, e *events, before, after snapshot) error {
	type ticket struct {
		ID           pgtype.UUID `json:"id"`
		TicketNumber int64       `json:"ticketNumber"`
	}
	fields := map[string]string{}
	ids := slices.Concat(before.parent, after.parent)
	for kind, field := range map[string]string{"blocked_by": "blockedBy", "relates_to": "relatesTo", "duplicates": "duplicates"} {
		if !slices.Equal(before.links[kind], after.links[kind]) {
			fields[kind] = field
			ids = slices.Concat(ids, before.links[kind], after.links[kind])
		}
	}
	newParent := !slices.Equal(before.parent, after.parent)
	if len(fields) == 0 && !newParent {
		return nil
	}
	rows, err := w.Queries.ListTicketNumbers(ctx, db.ListTicketNumbersParams{TeamID: w.Team, Ids: ids})
	if err != nil {
		return err
	}
	numbers := make(map[pgtype.UUID]int64, len(rows))
	for _, row := range rows {
		numbers[row.ID] = row.TicketNumber
	}
	tickets := func(ids []pgtype.UUID) []ticket {
		found := []ticket{}
		for _, id := range ids {
			found = append(found, ticket{id, numbers[id]})
		}
		return found
	}
	parent := func(ids []pgtype.UUID) any {
		if len(ids) == 0 {
			return nil
		}
		return tickets(ids)[0]
	}
	if newParent {
		if err := e.add("parent", parent(before.parent), parent(after.parent)); err != nil {
			return err
		}
	}
	for kind, field := range fields {
		if err := e.add(field, tickets(before.links[kind]), tickets(after.links[kind])); err != nil {
			return err
		}
	}
	return nil
}
