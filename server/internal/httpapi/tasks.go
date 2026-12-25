package httpapi

import (
	"context"
	"net/http"
	"regexp"
	"strings"
	"time"

	"github.com/Priyadharshan0903/Foglio/server/internal/database/db"
	"github.com/jackc/pgx/v5/pgtype"
)

var taskRank = regexp.MustCompile(`^[0-9A-Za-z]{1,64}$`)

// taskFields are the values a client can edit. Pointers tell a JSON null from a value.
type taskFields struct {
	Title       *string       `json:"title"`
	Description *string       `json:"description"`
	StatusID    *string       `json:"statusId"`
	Rank        *string       `json:"rank"`
	Type        *string       `json:"type"`
	Priority    *int32        `json:"priority"`
	Project     *string       `json:"project"`
	AssigneeID  *pgtype.UUID  `json:"assigneeId"`
	Labels      []string      `json:"labels"`
	DueAt       *time.Time    `json:"dueAt"`
	Estimate    *int32        `json:"estimate"`
	ParentID    *pgtype.UUID  `json:"parentId"`
	BlockedBy   []pgtype.UUID `json:"blockedBy"`
}

type task struct {
	ID           pgtype.UUID `json:"id"`
	TicketNumber int64       `json:"ticketNumber"`
	Version      int64       `json:"version"`
	taskFields
	CreatedAt    time.Time     `json:"createdAt"`
	UpdatedAt    time.Time     `json:"updatedAt"`
	CompletedAt  *time.Time    `json:"completedAt"`
	PullRequests []pullRequest `json:"pullRequests"`

	descriptionVersion int64
}

type status struct {
	ID       string `json:"id"`
	Name     string `json:"name"`
	Category string `json:"category"`
}

func listStatuses(r *http.Request, q *db.Queries, actor pgtype.UUID) (any, error) {
	var teamID pgtype.UUID
	if teamID.Scan(r.PathValue("team")) != nil {
		return nil, badInput
	}
	if err := requireMember(r.Context(), q, teamID, actor); err != nil {
		return nil, err
	}
	rows, err := q.ListStatuses(r.Context(), teamID)
	if err != nil {
		return nil, err
	}
	statuses := make([]status, 0, len(rows))
	for _, row := range rows {
		statuses = append(statuses, status{row.ID, row.Name, row.Category})
	}
	return map[string][]status{"statuses": statuses}, nil
}

func loadTasks(ctx context.Context, q *db.Queries, teamID pgtype.UUID, ids []pgtype.UUID) (map[pgtype.UUID]*task, error) {
	tasks := make(map[pgtype.UUID]*task, len(ids))
	if len(ids) == 0 {
		return tasks, nil
	}
	rows, err := q.ListTasks(ctx, db.ListTasksParams{TeamID: teamID, Ids: ids})
	if err != nil {
		return nil, err
	}
	for _, row := range rows {
		t := &task{ID: row.ID, TicketNumber: row.TicketNumber, Version: row.Version,
			CreatedAt: row.CreatedAt.Time.UTC(), UpdatedAt: row.UpdatedAt.Time.UTC(), CompletedAt: timeOrNil(row.CompletedAt),
			descriptionVersion: row.DescriptionVersion, PullRequests: []pullRequest{},
			taskFields: taskFields{Title: &row.Title, Description: &row.Description, StatusID: &row.StatusID, Rank: &row.Rank,
				Type: &row.Type, Priority: &row.Priority, Project: textOrNil(row.Project), AssigneeID: uuidOrNil(row.AssigneeID),
				Labels: append([]string{}, row.Labels...), DueAt: timeOrNil(row.DueAt), ParentID: uuidOrNil(row.ParentID),
				BlockedBy: append([]pgtype.UUID{}, row.BlockedBy...)}}
		if row.Estimate.Valid {
			t.Estimate = &row.Estimate.Int32
		}
		tasks[row.ID] = t
	}
	return tasks, addPullRequests(ctx, q, teamID, tasks, ids)
}

func (w write) task(ctx context.Context) (*task, error) {
	tasks, err := loadTasks(ctx, w.q, w.team, []pgtype.UUID{w.entity})
	if err != nil {
		return nil, err
	}
	if t := tasks[w.entity]; t != nil {
		return t, nil
	}
	return nil, itemGone
}

func (f *taskFields) valid() bool {
	if !validText(f.Title, 500) || strings.TrimSpace(*f.Title) == "" || !validText(f.Description, maxContent) ||
		!validText(f.StatusID, 80) || f.Rank == nil || !taskRank.MatchString(*f.Rank) || !optionalText(f.Project, 120) ||
		f.Type == nil || (*f.Type != "story" && *f.Type != "task" && *f.Type != "bug") ||
		f.Priority == nil || *f.Priority < 0 || *f.Priority > 4 || (f.Estimate != nil && *f.Estimate < 0) ||
		f.Labels == nil || len(f.Labels) > 20 || f.BlockedBy == nil || len(f.BlockedBy) > 20 {
		return false
	}
	for _, label := range f.Labels {
		if !validText(&label, 80) {
			return false
		}
	}
	seen := map[pgtype.UUID]bool{}
	for _, id := range f.BlockedBy {
		if !id.Valid || seen[id] {
			return false
		}
		seen[id] = true
	}
	return true
}

// checkAssignee runs only when the assignee changes. A task keeps an assignee who
// has left the team, and that must not block other edits to it.
func (w write) checkAssignee(ctx context.Context, id *pgtype.UUID) error {
	if id == nil {
		return nil
	}
	member, err := w.q.IsTeamMember(ctx, db.IsTeamMemberParams{TeamID: w.team, UserID: *id})
	if err == nil && !member {
		return &apiError{400, "Choose an assignee from this team."}
	}
	return err
}

// finishTask saves the blockers, checks relations and records the change. The team
// lock keeps two edits from each adding half of a cycle.
func (w write) finishTask(ctx context.Context, f taskFields) (any, error) {
	if err := w.q.ClearBlockers(ctx, db.ClearBlockersParams{TeamID: w.team, TaskID: w.entity}); err != nil {
		return nil, err
	}
	if err := w.q.AddBlockers(ctx, db.AddBlockersParams{TeamID: w.team, TaskID: w.entity, BlockedBy: f.BlockedBy}); err != nil {
		return nil, invalidReference(err)
	}
	cycle, err := w.q.HasRelationCycle(ctx, db.HasRelationCycleParams{TeamID: w.team, ID: w.entity})
	if err != nil {
		return nil, err
	}
	if cycle {
		return nil, &apiError{400, "This relation would create a circular task hierarchy or dependency."}
	}
	if err := w.record(ctx); err != nil {
		return nil, err
	}
	return w.task(ctx)
}

func createTask(r *http.Request, q *db.Queries, actor pgtype.UUID) (any, error) {
	empty, plain, none := "", "task", int32(0)
	input := struct {
		ID pgtype.UUID `json:"id"`
		taskFields
	}{taskFields: taskFields{Description: &empty, Type: &plain, Priority: &none, Labels: []string{}, BlockedBy: []pgtype.UUID{}}}
	if !read(r, &input) || !input.ID.Valid || !input.valid() {
		return nil, badInput
	}
	ctx, f := r.Context(), input.taskFields
	w, replayed, err := beginWrite(r, q, actor, input.ID, "task")
	if err != nil {
		return nil, err
	}
	if replayed {
		return w.task(ctx)
	}
	if err := w.checkNew(ctx); err != nil {
		return nil, err
	}
	if err := w.checkAssignee(ctx, f.AssigneeID); err != nil {
		return nil, err
	}
	err = q.CreateTask(ctx, db.CreateTaskParams{TeamID: w.team, ID: w.entity, Title: *f.Title, Description: *f.Description,
		StatusID: *f.StatusID, Rank: *f.Rank, Type: *f.Type, Priority: *f.Priority, Project: text(f.Project),
		AssigneeID: uuidValue(f.AssigneeID), Labels: f.Labels, DueAt: timeValue(f.DueAt), Estimate: intValue(f.Estimate),
		ParentID: uuidValue(f.ParentID)})
	if err != nil {
		return nil, invalidReference(err)
	}
	if _, err := q.AddAutomaticLinks(ctx, db.AddAutomaticLinksParams{TeamID: w.team, TaskID: w.entity}); err != nil {
		return nil, err
	}
	return w.finishTask(ctx, f)
}

// updateTask decodes the request over the current task, so fields that were not
// sent keep any value a teammate saved in the meantime.
func updateTask(r *http.Request, q *db.Queries, actor pgtype.UUID) (any, error) {
	var id pgtype.UUID
	if id.Scan(r.PathValue("task")) != nil {
		return nil, badInput
	}
	w, replayed, err := beginWrite(r, q, actor, id, "task")
	if err != nil {
		return nil, err
	}
	ctx := r.Context()
	current, err := w.task(ctx)
	if err != nil || replayed {
		return current, err
	}
	description, assignee := *current.Description, uuidValue(current.AssigneeID)
	input := struct {
		BaseVersion *int64 `json:"baseVersion"`
		taskFields
	}{taskFields: current.taskFields}
	if !read(r, &input) || !input.valid() {
		return nil, badInput
	}
	f := input.taskFields
	if *f.Description != description {
		if input.BaseVersion == nil {
			return nil, badInput
		}
		if *input.BaseVersion < current.descriptionVersion {
			return nil, &apiError{412, "Someone else changed this description. Review their version and try again."}
		}
	}
	if uuidValue(f.AssigneeID) != assignee {
		if err := w.checkAssignee(ctx, f.AssigneeID); err != nil {
			return nil, err
		}
	}
	err = q.UpdateTask(ctx, db.UpdateTaskParams{TeamID: w.team, ID: w.entity, Title: *f.Title, Description: *f.Description,
		StatusID: *f.StatusID, Rank: *f.Rank, Type: *f.Type, Priority: *f.Priority, Project: text(f.Project),
		AssigneeID: uuidValue(f.AssigneeID), Labels: f.Labels, DueAt: timeValue(f.DueAt), Estimate: intValue(f.Estimate),
		ParentID: uuidValue(f.ParentID)})
	if err != nil {
		return nil, invalidReference(err)
	}
	return w.finishTask(ctx, f)
}

func deleteTask(r *http.Request, q *db.Queries, actor pgtype.UUID) (any, error) {
	var id pgtype.UUID
	if id.Scan(r.PathValue("task")) != nil || r.ContentLength != 0 {
		return nil, badInput
	}
	w, replayed, err := beginWrite(r, q, actor, id, "task")
	if err != nil || replayed {
		return nil, err
	}
	deleted, err := q.DeleteTask(r.Context(), db.DeleteTaskParams{TeamID: w.team, ID: id})
	if err != nil {
		return nil, err
	}
	if deleted == 0 {
		return nil, itemGone
	}
	return nil, w.record(r.Context())
}

func uuidOrNil(id pgtype.UUID) *pgtype.UUID {
	if !id.Valid {
		return nil
	}
	return &id
}

func uuidValue(id *pgtype.UUID) pgtype.UUID {
	if id == nil {
		return pgtype.UUID{}
	}
	return *id
}

func timeOrNil(t pgtype.Timestamptz) *time.Time {
	if !t.Valid {
		return nil
	}
	utc := t.Time.UTC()
	return &utc
}

func timeValue(t *time.Time) pgtype.Timestamptz {
	if t == nil {
		return pgtype.Timestamptz{}
	}
	return pgtype.Timestamptz{Time: *t, Valid: true}
}

func intValue(n *int32) pgtype.Int4 {
	if n == nil {
		return pgtype.Int4{}
	}
	return pgtype.Int4{Int32: *n, Valid: true}
}
