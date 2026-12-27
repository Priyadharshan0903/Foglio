// Package inbox tells people about changes to the tasks they follow.
package inbox

import (
	"context"
	"fmt"
	"slices"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/changefeed"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database/db"
	"github.com/jackc/pgx/v5/pgtype"
	"github.com/jackc/pgx/v5/pgxpool"
)

const pageSize = 50

type Service struct{ pool *pgxpool.Pool }

func NewService(pool *pgxpool.Pool) *Service { return &Service{pool} }

func (s *Service) List(ctx context.Context, user pgtype.UUID, before int64) (page Page, err error) {
	err = database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		rows, err := q.ListNotifications(ctx, db.ListNotificationsParams{UserID: user, Before: before, PageSize: pageSize + 1})
		if err != nil {
			return err
		}
		page = Page{Notifications: []Notification{}, HasMore: len(rows) > pageSize}
		for _, row := range rows[:min(len(rows), pageSize)] {
			n := Notification{ID: row.ID, Kind: row.Kind, TeamID: row.TeamID, TaskID: row.TaskID, Ticket: fmt.Sprintf("%s-%d", row.TicketKey, row.TicketNumber),
				TaskTitle: row.Title, CommentID: database.UUIDOrNil(row.CommentID), ActorID: database.UUIDOrNil(row.ActorID), ActorName: database.TextOrNil(row.ActorName),
				AssigneeID: database.UUIDOrNil(row.AssigneeID), StatusName: database.TextOrNil(row.StatusName), CreatedAt: row.CreatedAt.Time.UTC(), ReadAt: database.TimeOrNil(row.ReadAt)}
			if n.CommentID != nil {
				n.CommentText = &row.CommentText
			}
			page.Notifications = append(page.Notifications, n)
		}
		page.UnreadCount, err = q.CountUnread(ctx, user)
		return err
	})
	return page, err
}

func (s *Service) Mark(ctx context.Context, user pgtype.UUID, id int64, read bool) error {
	found, err := database.New(s.pool).MarkNotification(ctx, db.MarkNotificationParams{ID: id, UserID: user, Read: read})
	if err == nil && found == 0 {
		return changefeed.ErrItemGone
	}
	return err
}

// MarkAll stops at the newest notification the person has seen, so one that arrives in the
// meantime stays unread.
func (s *Service) MarkAll(ctx context.Context, user pgtype.UUID, upTo int64) error {
	return database.New(s.pool).MarkNotificationsRead(ctx, db.MarkNotificationsReadParams{UserID: user, UpTo: upTo})
}

// Subscription changes nothing when subscribed is nil.
func (s *Service) Subscription(ctx context.Context, team, task, user pgtype.UUID, subscribed *bool) (current Subscription, err error) {
	err = database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		if err := changefeed.RequireMember(ctx, q, team, user); err != nil {
			return err
		}
		open, err := q.IsOpenTask(ctx, db.IsOpenTaskParams{TeamID: team, ID: task})
		if err != nil {
			return err
		}
		if !open {
			return changefeed.ErrItemGone
		}
		if subscribed != nil {
			if err := q.Subscribe(ctx, db.SubscribeParams{TeamID: team, TaskID: task, UserID: user, Subscribed: *subscribed}); err != nil {
				return err
			}
		}
		ids, err := q.ListSubscribers(ctx, db.ListSubscribersParams{TeamID: team, TaskID: task})
		current = Subscription{slices.Contains(ids, user), append([]pgtype.UUID{}, ids...)}
		return err
	})
	return current, err
}
