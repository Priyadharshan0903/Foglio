package tasks

import (
	"context"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/changefeed"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database/db"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/httpapi"
	"github.com/jackc/pgx/v5/pgtype"
)

const trashPage = 200

var errNotInTrash = httpapi.NewError(409, "Move this task to the trash before deleting it.")

// Trash holds the tasks that were deleted last, newest first.
type Trash struct {
	Tasks   []*Task `json:"tasks"`
	HasMore bool    `json:"hasMore"`
}

func (s *Service) Trash(ctx context.Context, team, user pgtype.UUID) (trash Trash, err error) {
	err = database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		if err := changefeed.RequireMember(ctx, q, team, user); err != nil {
			return err
		}
		ids, err := q.ListTrash(ctx, db.ListTrashParams{TeamID: team, PageSize: trashPage + 1})
		if err != nil {
			return err
		}
		trash = Trash{Tasks: []*Task{}, HasMore: len(ids) > trashPage}
		found, err := s.load(ctx, q, team, ids[:min(len(ids), trashPage)], true)
		for _, id := range ids {
			if t := found[id]; t != nil {
				trash.Tasks = append(trash.Tasks, t)
			}
		}
		return err
	})
	return trash, err
}

// MoveToTrash keeps the task's links, so restoring it brings them back. Other Macs see a
// deleted task and remove links to it by themselves.
func (s *Service) MoveToTrash(ctx context.Context, op changefeed.Operation) error {
	return database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		w, replayed, err := changefeed.Begin(ctx, q, op)
		if err != nil || replayed {
			return err
		}
		moved, err := q.TrashTask(ctx, db.TrashTaskParams{TeamID: w.Team, ID: w.Item})
		if err != nil {
			return err
		}
		if moved == 0 {
			return changefeed.ErrItemGone
		}
		return recordTrash(ctx, w, true)
	})
}

// Restore also sends the tasks that show this one, because other Macs removed those links
// when it went to the trash.
func (s *Service) Restore(ctx context.Context, op changefeed.Operation) (task *Task, err error) {
	err = database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		w, replayed, err := changefeed.Begin(ctx, q, op)
		if err != nil {
			return err
		}
		if !replayed {
			if err := restore(ctx, w); err != nil {
				return err
			}
		}
		task, err = s.Find(ctx, q, op.Team, op.Item)
		return err
	})
	return task, err
}

func restore(ctx context.Context, w changefeed.Write) error {
	restored, err := w.Queries.RestoreTask(ctx, db.RestoreTaskParams{TeamID: w.Team, ID: w.Item})
	if err != nil {
		return err
	}
	if restored == 0 {
		return changefeed.ErrItemGone
	}
	if err := recordTrash(ctx, w, false); err != nil {
		return err
	}
	linked, err := w.Queries.ListTasksShowing(ctx, db.ListTasksShowingParams{TeamID: w.Team, ID: w.Item})
	if err != nil {
		return err
	}
	return RecordChanges(ctx, w.Queries, w.Team, w.Actor, linked)
}

func recordTrash(ctx context.Context, w changefeed.Write, trashed bool) error {
	change, err := w.RecordNumber(ctx)
	if err != nil {
		return err
	}
	var e events
	if err := e.add("trashed", !trashed, trashed); err != nil {
		return err
	}
	return e.save(ctx, w, change)
}

// Delete accepts only tasks in the trash, so a task that a teammate has just restored is not
// lost to someone emptying an older view of the trash.
func (s *Service) Delete(ctx context.Context, op changefeed.Operation) error {
	return database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		w, replayed, err := changefeed.Begin(ctx, q, op)
		if err != nil || replayed {
			return err
		}
		deleted, err := q.DeleteTask(ctx, db.DeleteTaskParams{TeamID: w.Team, ID: w.Item})
		if err != nil {
			return err
		}
		if deleted == 0 {
			if _, err := s.Find(ctx, q, w.Team, w.Item); err != nil {
				return err
			}
			return errNotInTrash
		}
		if err := q.DeleteTaskEvents(ctx, db.DeleteTaskEventsParams{TeamID: w.Team, TaskID: w.Item}); err != nil {
			return err
		}
		return w.Record(ctx)
	})
}
