package inbox

import (
	"context"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/changefeed"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database/db"
	"github.com/jackc/pgx/v5/pgtype"
)

// Notifier implements tasks.Inbox and comments.Inbox. It writes in the transaction of the
// change, so a refused edit tells nobody and a repeated request does not tell anyone twice.
type Notifier struct{}

// TaskCreated subscribes the person who made the task and the assignee.
func (n Notifier) TaskCreated(ctx context.Context, w changefeed.Write, assignee pgtype.UUID) error {
	if err := subscribe(ctx, w, w.Item, w.Actor); err != nil {
		return err
	}
	return n.TaskChanged(ctx, w, assignee, "")
}

// TaskChanged subscribes a new assignee before it tells everyone, so they hear about it too.
func (Notifier) TaskChanged(ctx context.Context, w changefeed.Write, assignee pgtype.UUID, status string) error {
	if assignee.Valid {
		if err := subscribe(ctx, w, w.Item, assignee); err != nil {
			return err
		}
		if err := notify(ctx, w, db.NotifyParams{TaskID: w.Item, Kind: "assigned", AssigneeID: assignee}); err != nil {
			return err
		}
	}
	if status != "" {
		return notify(ctx, w, db.NotifyParams{TaskID: w.Item, Kind: "status", StatusID: pgtype.Text{String: status, Valid: true}})
	}
	return nil
}

// CommentAdded subscribes the author.
func (Notifier) CommentAdded(ctx context.Context, w changefeed.Write, task pgtype.UUID, reply bool) error {
	if err := subscribe(ctx, w, task, w.Actor); err != nil {
		return err
	}
	kind := "comment"
	if reply {
		kind = "reply"
	}
	return notify(ctx, w, db.NotifyParams{TaskID: task, CommentID: w.Item, Kind: kind})
}

func subscribe(ctx context.Context, w changefeed.Write, task, user pgtype.UUID) error {
	return w.Queries.AutoSubscribe(ctx, db.AutoSubscribeParams{TeamID: w.Team, TaskID: task, UserID: user})
}

func notify(ctx context.Context, w changefeed.Write, n db.NotifyParams) error {
	n.TeamID, n.ActorID = w.Team, w.Actor
	if err := w.Queries.RemoveOldNotifications(ctx, db.RemoveOldNotificationsParams{TeamID: w.Team, TaskID: n.TaskID}); err != nil {
		return err
	}
	return w.Queries.Notify(ctx, n)
}
