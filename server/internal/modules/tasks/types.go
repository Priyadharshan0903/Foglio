package tasks

import (
	"context"
	"encoding/json"
	"errors"
	"regexp"
	"strings"
	"time"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/changefeed"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database/db"
	"github.com/jackc/pgx/v5/pgtype"
)

const maxDescription = 262_144

var rank = regexp.MustCompile(`^[0-9A-Za-z]{1,64}$`)

// Fields are what a client can edit. Pointers tell a JSON null from a value.
type Fields struct {
	Title       *string       `json:"title"`
	Description *string       `json:"description"`
	StatusID    *string       `json:"statusId"`
	Rank        *string       `json:"rank"`
	Type        *string       `json:"type"`
	Priority    *int32        `json:"priority"`
	Project     *string       `json:"project"`
	AssigneeID  *pgtype.UUID  `json:"assigneeId"`
	Labels      Labels        `json:"labels"`
	DueAt       *time.Time    `json:"dueAt"`
	DueOn       *pgtype.Date  `json:"dueOn"`
	Estimate    *int32        `json:"estimate"`
	CycleID     *pgtype.UUID  `json:"cycleId"`
	ParentID    *pgtype.UUID  `json:"parentId"`
	BlockedBy   []pgtype.UUID `json:"blockedBy"`
	RelatesTo   []pgtype.UUID `json:"relatesTo"`
	Duplicates  []pgtype.UUID `json:"duplicates"`
}

// Labels refuses a null, which Go would decode as an empty name.
type Labels []string

func (l *Labels) UnmarshalJSON(data []byte) error {
	var names []*string
	if err := json.Unmarshal(data, &names); err != nil || names == nil {
		*l = nil
		return err
	}
	*l = make(Labels, 0, len(names))
	for _, name := range names {
		if name == nil || strings.TrimSpace(*name) == "" {
			return errors.New("a label needs a name")
		}
		*l = append(*l, strings.TrimSpace(*name))
	}
	return nil
}

func (f *Fields) valid() bool {
	if !database.ValidText(f.Title, 500) || strings.TrimSpace(*f.Title) == "" || !database.ValidText(f.Description, maxDescription) ||
		!database.ValidText(f.StatusID, 80) || f.Rank == nil || !rank.MatchString(*f.Rank) || !database.ValidOptionalText(f.Project, 120) ||
		f.Type == nil || (*f.Type != "story" && *f.Type != "task" && *f.Type != "bug") ||
		f.Priority == nil || *f.Priority < 0 || *f.Priority > 4 || (f.Estimate != nil && *f.Estimate < 0) || !database.ValidOptionalTime(f.DueAt) || !database.ValidOptionalDate(f.DueOn) ||
		f.Labels == nil || len(f.Labels) > 20 {
		return false
	}
	for _, label := range f.Labels {
		if !database.ValidText(&label, 80) {
			return false
		}
	}
	return validLinks(f.BlockedBy) && validLinks(f.RelatesTo) && validLinks(f.Duplicates)
}

// settleDue makes dueAt and dueOn agree after an edit. An app that knows only dueAt sends the
// start of the day in its own time zone, so the nearest midnight in UTC is the day that was
// meant. When dueOn changes, dueAt becomes 11:00 UTC. That is the same day from UTC-11 to
// UTC+12, and still the nearest to its own midnight.
func (f *Fields) settleDue(dueAt pgtype.Timestamptz, dueOn pgtype.Date) {
	sent := database.Date(f.DueOn)
	if sent.Valid != dueOn.Valid || !sent.Time.Equal(dueOn.Time) {
		f.DueAt = nil
		if f.DueOn != nil {
			at := f.DueOn.Time.Add(11 * time.Hour)
			f.DueAt = &at
		}
		return
	}
	if f.DueAt == nil {
		f.DueOn = nil
	} else if !dueAt.Valid || !f.DueAt.Equal(dueAt.Time) {
		nearest := f.DueAt.UTC().Add(12 * time.Hour)
		if nearest.Year() > 9999 {
			nearest = f.DueAt.UTC()
		}
		f.DueOn = &pgtype.Date{Time: time.Date(nearest.Year(), nearest.Month(), nearest.Day(), 0, 0, 0, 0, time.UTC), Valid: true}
	}
}

type Task struct {
	ID           pgtype.UUID `json:"id"`
	TicketNumber int64       `json:"ticketNumber"`
	Version      int64       `json:"version"`
	Fields
	ProjectID    *pgtype.UUID  `json:"projectId"`
	CreatedBy    *pgtype.UUID  `json:"createdBy"`
	CreatedAt    time.Time     `json:"createdAt"`
	UpdatedAt    time.Time     `json:"updatedAt"`
	StartedAt    *time.Time    `json:"startedAt"`
	CompletedAt  *time.Time    `json:"completedAt"`
	CanceledAt   *time.Time    `json:"canceledAt"`
	TrashedAt    *time.Time    `json:"trashedAt"`
	PullRequests []PullRequest `json:"pullRequests"`

	descriptionVersion int64
}

// PullRequest is what a task's card shows about a pull request.
type PullRequest struct {
	RepositoryID int64  `json:"repositoryId"`
	Repository   string `json:"repository"`
	Number       int64  `json:"number"`
	Title        string `json:"title"`
	URL          string `json:"url"`
	State        string `json:"state"`
	Review       string `json:"review"`
	Manual       bool   `json:"manual"`
}

// PullRequests is what tasks need from GitHub. It is passed in, because the GitHub code
// also uses this package.
type PullRequests interface {
	// LinkNewTask finds pull requests that named the ticket before the task existed.
	LinkNewTask(ctx context.Context, q *db.Queries, team, task pgtype.UUID) error
	ForTasks(ctx context.Context, q *db.Queries, team pgtype.UUID, tasks []pgtype.UUID) (map[pgtype.UUID][]PullRequest, error)
}

// Projects is what tasks need from projects. It is passed in, because the projects code also
// uses this package.
type Projects interface {
	// Named finds the team's project by name, and creates it when there is none.
	Named(ctx context.Context, w changefeed.Write, name string) (pgtype.UUID, error)
}

// Inbox is what tasks need from the inbox.
type Inbox interface {
	// Both run in the transaction of the change. The assignee and status are empty when there
	// is no new one.
	TaskCreated(ctx context.Context, w changefeed.Write, assignee pgtype.UUID) error
	TaskChanged(ctx context.Context, w changefeed.Write, assignee pgtype.UUID, status string) error
}

// Edit changes the fields it wants to and leaves the rest. It returns the version the
// person was looking at, which is needed only when the description changes.
type Edit func(*Fields) (baseVersion *int64, err error)
