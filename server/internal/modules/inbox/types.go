package inbox

import (
	"time"

	"github.com/jackc/pgx/v5/pgtype"
)

// Notification has what a list shows, so an app does not have to load the task first.
type Notification struct {
	ID          int64        `json:"id"`
	Kind        string       `json:"kind"`
	TeamID      pgtype.UUID  `json:"teamId"`
	TaskID      pgtype.UUID  `json:"taskId"`
	Ticket      string       `json:"ticket"`
	TaskTitle   string       `json:"taskTitle"`
	CommentID   *pgtype.UUID `json:"commentId"`
	CommentText *string      `json:"commentText"`
	ActorID     *pgtype.UUID `json:"actorId"`
	ActorName   *string      `json:"actorName"`
	AssigneeID  *pgtype.UUID `json:"assigneeId"`
	StatusName  *string      `json:"statusName"`
	CreatedAt   time.Time    `json:"createdAt"`
	ReadAt      *time.Time   `json:"readAt"`
}

// Page holds notifications, newest first. UnreadCount covers the whole inbox.
type Page struct {
	Notifications []Notification `json:"notifications"`
	HasMore       bool           `json:"hasMore"`
	UnreadCount   int64          `json:"unreadCount"`
}

// Subscription says who hears about a task.
type Subscription struct {
	Subscribed bool          `json:"subscribed"`
	UserIDs    []pgtype.UUID `json:"userIds"`
}
