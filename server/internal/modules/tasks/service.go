// Package tasks holds a team's tasks, their statuses and how they relate to each other.
package tasks

import (
	"context"
	"strings"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/changefeed"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database/db"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/httpapi"
	"github.com/jackc/pgx/v5/pgtype"
	"github.com/jackc/pgx/v5/pgxpool"
)

// Kind marks a task in the team's changes.
const Kind = "task"

var (
	errAssignee           = httpapi.NewError(400, "Choose an assignee from this team.")
	errCircular           = httpapi.NewError(400, "This relation would create a circular task hierarchy or dependency.")
	errStoryParent        = httpapi.NewError(400, "A story has no parent. Link it to the other task instead.")
	errNotAStory          = httpapi.NewError(400, "Only a story can have sub-items.")
	errHasSubItems        = httpapi.NewError(400, "This has sub-items, so it must be a story without a parent. Move them to another story first.")
	errDescriptionChanged = httpapi.NewError(412, "Someone else changed this description. Review their version and try again.")
)

type Service struct {
	pool         *pgxpool.Pool
	pullRequests PullRequests
	projects     Projects
	inbox        Inbox
}

func NewService(pool *pgxpool.Pool, pullRequests PullRequests, projects Projects, inbox Inbox) *Service {
	return &Service{pool, pullRequests, projects, inbox}
}

func (s *Service) Create(ctx context.Context, op changefeed.Operation, f Fields) (task *Task, err error) {
	if !f.valid() {
		return nil, httpapi.BadInput
	}
	err = database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		w, replayed, err := changefeed.Begin(ctx, q, op)
		if err != nil {
			return err
		}
		if !replayed {
			if err := s.insert(ctx, w, f); err != nil {
				return err
			}
		}
		task, err = s.Find(ctx, q, op.Team, op.Item)
		return err
	})
	return task, err
}

func (s *Service) insert(ctx context.Context, w changefeed.Write, f Fields) error {
	if err := w.CheckNew(ctx); err != nil {
		return err
	}
	f.settleDue(pgtype.Timestamptz{}, pgtype.Date{})
	if err := checkAssignee(ctx, w, f.AssigneeID); err != nil {
		return err
	}
	if err := checkParent(ctx, w, f); err != nil {
		return err
	}
	project, err := s.findProject(ctx, w, f.Project)
	if err != nil {
		return err
	}
	if err := w.Queries.CreateTask(ctx, db.CreateTaskParams{TeamID: w.Team, ID: w.Item, Title: *f.Title, Description: *f.Description,
		StatusID: *f.StatusID, Rank: *f.Rank, Type: *f.Type, Priority: *f.Priority, ProjectID: project,
		AssigneeID: database.UUID(f.AssigneeID), DueAt: database.Time(f.DueAt), DueOn: database.Date(f.DueOn), Estimate: database.Int(f.Estimate),
		CycleID: database.UUID(f.CycleID), ParentID: database.UUID(f.ParentID), CreatedBy: w.Actor}); err != nil {
		return invalidReference(err)
	}
	if err := saveLabels(ctx, w, nil, f.Labels); err != nil {
		return err
	}
	if err := s.pullRequests.LinkNewTask(ctx, w.Queries, w.Team, w.Item); err != nil {
		return err
	}
	if err := saveRelations(ctx, w, nil, f); err != nil {
		return err
	}
	if err := s.inbox.TaskCreated(ctx, w, database.UUID(f.AssigneeID)); err != nil {
		return err
	}
	return w.Record(ctx)
}

// Update refuses to replace a description that changed since the edit began. Other fields
// keep the latest value.
func (s *Service) Update(ctx context.Context, op changefeed.Operation, edit Edit) (task *Task, err error) {
	err = database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		w, replayed, err := changefeed.Begin(ctx, q, op)
		if err != nil {
			return err
		}
		task, err = s.Find(ctx, q, op.Team, op.Item)
		if err != nil || replayed {
			return err
		}
		before := takeSnapshot(task)
		if err := s.update(ctx, w, task, before, edit); err != nil {
			return err
		}
		change, err := w.RecordNumber(ctx)
		if err != nil {
			return err
		}
		if task, err = s.Find(ctx, q, op.Team, op.Item); err != nil {
			return err
		}
		after := takeSnapshot(task)
		if err := s.notify(ctx, w, before, after); err != nil {
			return err
		}
		return saveHistory(ctx, w, change, before, after)
	})
	return task, err
}

func (s *Service) notify(ctx context.Context, w changefeed.Write, before, after snapshot) error {
	assignee, status := pgtype.UUID{}, ""
	if after.assignee != before.assignee {
		assignee = after.assignee
	}
	if after.status != before.status {
		status = after.status
	}
	if !assignee.Valid && status == "" {
		return nil
	}
	return s.inbox.TaskChanged(ctx, w, assignee, status)
}

// update keeps a parent that is in the trash, because the edit could not show it. A story
// cannot have one, so becoming a story clears it.
func (s *Service) update(ctx context.Context, w changefeed.Write, current *Task, before snapshot, edit Edit) error {
	f, description, assignee := current.Fields, *current.Description, database.UUID(current.AssigneeID)
	kind, parent := *current.Type, database.UUID(current.ParentID)
	dueAt, dueOn := database.Time(current.DueAt), database.Date(current.DueOn)
	baseVersion, err := edit(&f)
	if err != nil {
		return err
	}
	if !f.valid() {
		return httpapi.BadInput
	}
	f.settleDue(dueAt, dueOn)
	if *f.Description != description {
		if baseVersion == nil {
			return httpapi.BadInput
		}
		if *baseVersion < current.descriptionVersion {
			return errDescriptionChanged
		}
	}
	if database.UUID(f.AssigneeID) != assignee {
		if err := checkAssignee(ctx, w, f.AssigneeID); err != nil {
			return err
		}
	}
	sameParent := database.UUID(f.ParentID) == parent
	if *f.Type != kind || !sameParent {
		if err := checkParent(ctx, w, f); err != nil {
			return err
		}
	}
	project := database.UUID(current.ProjectID)
	if name := database.Text(f.Project); name != before.project {
		if project, err = s.findProject(ctx, w, f.Project); err != nil {
			return err
		}
	}
	if err := w.Queries.UpdateTask(ctx, db.UpdateTaskParams{TeamID: w.Team, ID: w.Item, Title: *f.Title, Description: *f.Description,
		StatusID: *f.StatusID, Rank: *f.Rank, Type: *f.Type, Priority: *f.Priority, ProjectID: project,
		AssigneeID: database.UUID(f.AssigneeID), DueAt: database.Time(f.DueAt), DueOn: database.Date(f.DueOn), Estimate: database.Int(f.Estimate),
		CycleID: database.UUID(f.CycleID), ParentID: database.UUID(f.ParentID), KeepParent: sameParent && *f.Type != "story"}); err != nil {
		return invalidReference(err)
	}
	if err := saveLabels(ctx, w, before.labels, f.Labels); err != nil {
		return err
	}
	return saveRelations(ctx, w, before.links, f)
}

// findProject takes the name, because apps from before projects know only that.
func (s *Service) findProject(ctx context.Context, w changefeed.Write, name *string) (pgtype.UUID, error) {
	if name == nil || strings.TrimSpace(*name) == "" {
		return pgtype.UUID{}, nil
	}
	return s.projects.Named(ctx, w, strings.TrimSpace(*name))
}

// checkAssignee runs only when the assignee changes. A task keeps an assignee who has left
// the team, and that must not block other edits to it.
func checkAssignee(ctx context.Context, w changefeed.Write, id *pgtype.UUID) error {
	if id == nil {
		return nil
	}
	member, err := w.Queries.IsTeamMember(ctx, db.IsTeamMemberParams{TeamID: w.Team, UserID: *id})
	if err == nil && !member {
		return errAssignee
	}
	return err
}

// checkParent allows sub-items only under a story, one level deep. It runs only when the
// type or parent changes, because older libraries hold other combinations and those must
// stay editable.
func checkParent(ctx context.Context, w changefeed.Write, f Fields) error {
	story := *f.Type == "story"
	if story && f.ParentID != nil {
		return errStoryParent
	}
	rules, err := w.Queries.ParentRules(ctx, db.ParentRulesParams{TeamID: w.Team, ParentID: database.UUID(f.ParentID), ID: w.Item})
	if err != nil {
		return err
	}
	if rules.HasSubItems && !story {
		return errHasSubItems
	}
	switch {
	case f.ParentID == nil || rules.ParentType == "story":
		return nil
	case rules.ParentType == "":
		return httpapi.BadInput
	default:
		return errNotAStory
	}
}

// invalidReference turns a missing status, cycle, parent or blocker into a client error.
func invalidReference(err error) error {
	if database.IsInvalidReference(err) {
		return httpapi.BadInput
	}
	return err
}

// Find returns one task as it is inside the caller's transaction. The caller has already
// checked access.
func (s *Service) Find(ctx context.Context, q *db.Queries, team, id pgtype.UUID) (*Task, error) {
	tasks, err := s.Load(ctx, q, team, []pgtype.UUID{id})
	if err != nil {
		return nil, err
	}
	if t := tasks[id]; t != nil {
		return t, nil
	}
	return nil, changefeed.ErrItemGone
}

// Load finds tasks for the team's changes. The caller has already checked access. A
// deleted task is missing from the result, and so is one in the trash: a Mac that does not
// know about the trash must not show it as a normal card.
func (s *Service) Load(ctx context.Context, q *db.Queries, team pgtype.UUID, ids []pgtype.UUID) (map[pgtype.UUID]*Task, error) {
	return s.load(ctx, q, team, ids, false)
}

func (s *Service) load(ctx context.Context, q *db.Queries, team pgtype.UUID, ids []pgtype.UUID, trashed bool) (map[pgtype.UUID]*Task, error) {
	tasks := make(map[pgtype.UUID]*Task, len(ids))
	if len(ids) == 0 {
		return tasks, nil
	}
	rows, err := q.ListTasks(ctx, db.ListTasksParams{TeamID: team, Ids: ids, Trashed: trashed})
	if err != nil {
		return nil, err
	}
	linked, err := s.pullRequests.ForTasks(ctx, q, team, ids)
	if err != nil {
		return nil, err
	}
	for _, row := range rows {
		t := &Task{ID: row.ID, TicketNumber: row.TicketNumber, Version: row.Version,
			CreatedBy: database.UUIDOrNil(row.CreatedBy), CreatedAt: row.CreatedAt.Time.UTC(), UpdatedAt: row.UpdatedAt.Time.UTC(),
			StartedAt: database.TimeOrNil(row.StartedAt), CompletedAt: database.TimeOrNil(row.CompletedAt), CanceledAt: database.TimeOrNil(row.CanceledAt),
			ProjectID: database.UUIDOrNil(row.ProjectID), TrashedAt: database.TimeOrNil(row.TrashedAt),
			descriptionVersion: row.DescriptionVersion, PullRequests: append([]PullRequest{}, linked[row.ID]...),
			Fields: Fields{Title: &row.Title, Description: &row.Description, StatusID: &row.StatusID, Rank: &row.Rank,
				Type: &row.Type, Priority: &row.Priority, Project: database.TextOrNil(row.Project), AssigneeID: database.UUIDOrNil(row.AssigneeID),
				Labels: append([]string{}, row.Labels...), DueAt: database.TimeOrNil(row.DueAt), DueOn: database.DateOrNil(row.DueOn), CycleID: database.UUIDOrNil(row.CycleID), ParentID: database.UUIDOrNil(row.ParentID),
				BlockedBy: append([]pgtype.UUID{}, row.BlockedBy...), RelatesTo: append([]pgtype.UUID{}, row.RelatesTo...),
				Duplicates: append([]pgtype.UUID{}, row.Duplicates...)}}
		if row.Estimate.Valid {
			t.Estimate = &row.Estimate.Int32
		}
		tasks[row.ID] = t
	}
	return tasks, nil
}

// RecordChanges makes other Macs fetch tasks whose card looks different because of
// something outside the task, such as a pull request. The caller holds the team's lock.
func RecordChanges(ctx context.Context, q *db.Queries, team, actor pgtype.UUID, ids []pgtype.UUID) error {
	_, err := changefeed.RecordItems(ctx, q, team, actor, Kind, ids)
	return err
}
