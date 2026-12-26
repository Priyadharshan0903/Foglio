// Package projects holds work that several teams of one organization can share.
package projects

import (
	"context"
	"errors"
	"slices"

	"github.com/Priyadharshan0903/Foglio/server/internal/modules/tasks"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/changefeed"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database/db"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/httpapi"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgtype"
	"github.com/jackc/pgx/v5/pgxpool"
)

// Kind marks a project in the changes of each of its teams.
const Kind = "project"

var (
	errName  = httpapi.NewError(409, "A project with this name already exists in one of its teams.")
	errLead  = httpapi.NewError(400, "Choose a lead from this organization.")
	errDates = httpapi.NewError(400, "The target date can’t be before the start date.")
)

type Service struct{ pool *pgxpool.Pool }

func NewService(pool *pgxpool.Pool) *Service { return &Service{pool} }

func (s *Service) List(ctx context.Context, team, user pgtype.UUID) (projects []*Project, err error) {
	err = database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		if err := changefeed.RequireMember(ctx, q, team, user); err != nil {
			return err
		}
		ids, err := q.ListTeamProjects(ctx, team)
		if err != nil {
			return err
		}
		found, err := Load(ctx, q, team, ids)
		projects = make([]*Project, 0, len(found))
		for _, id := range ids {
			if found[id] != nil {
				projects = append(projects, found[id])
			}
		}
		return err
	})
	return projects, err
}

// Load finds projects for the team's changes. One that the team is not part of anymore is
// missing, so its Macs remove it.
func Load(ctx context.Context, q *db.Queries, team pgtype.UUID, ids []pgtype.UUID) (map[pgtype.UUID]*Project, error) {
	rows, err := q.GetProjects(ctx, db.GetProjectsParams{TeamID: team, Ids: ids})
	projects := make(map[pgtype.UUID]*Project, len(rows))
	for _, row := range rows {
		projects[row.ID] = &Project{ID: row.ID, TeamIDs: row.TeamIds, CreatedAt: row.CreatedAt.Time.UTC(), UpdatedAt: row.UpdatedAt.Time.UTC(),
			Fields: Fields{Name: &row.Name, Description: &row.Description, Status: &row.Status, LeadID: database.UUIDOrNil(row.LeadID),
				StartOn: database.DateOrNil(row.StartOn), TargetOn: database.DateOrNil(row.TargetOn)}}
	}
	return projects, err
}

func find(ctx context.Context, w changefeed.Write) (*Project, error) {
	projects, err := Load(ctx, w.Queries, w.Team, []pgtype.UUID{w.Item})
	if err == nil && projects[w.Item] == nil {
		return nil, changefeed.ErrItemGone
	}
	return projects[w.Item], err
}

func (s *Service) Create(ctx context.Context, op changefeed.Operation, f Fields) (project *Project, err error) {
	if !f.clean() {
		return nil, httpapi.BadInput
	}
	err = database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		w, replayed, err := changefeed.Begin(ctx, q, op)
		if err != nil {
			return err
		}
		if !replayed {
			if err := insert(ctx, w, f); err != nil {
				return err
			}
		}
		project, err = find(ctx, w)
		return err
	})
	return project, err
}

func insert(ctx context.Context, w changefeed.Write, f Fields) error {
	if err := w.CheckNew(ctx); err != nil {
		return err
	}
	used, err := w.Queries.ProjectExists(ctx, w.Item)
	if err != nil {
		return err
	}
	if used {
		return changefeed.ErrIDInUse
	}
	if err := check(ctx, w, f, []pgtype.UUID{w.Team}, nil); err != nil {
		return err
	}
	if err := w.Queries.AddProject(ctx, db.AddProjectParams{TeamID: w.Team, ID: w.Item, Name: *f.Name, Description: *f.Description, Status: *f.Status,
		LeadID: database.UUID(f.LeadID), StartOn: database.Date(f.StartOn), TargetOn: database.Date(f.TargetOn)}); err != nil {
		if database.IsDuplicate(err) {
			return changefeed.ErrIDInUse
		}
		return err
	}
	return w.Record(ctx)
}

// check refuses a lead only when it is a new one. A project keeps a lead who has left the
// organization, and that must not block other edits to it.
func check(ctx context.Context, w changefeed.Write, f Fields, teams []pgtype.UUID, lead *pgtype.UUID) error {
	if f.StartOn != nil && f.TargetOn != nil && f.TargetOn.Time.Before(f.StartOn.Time) {
		return errDates
	}
	if f.LeadID != nil && database.UUID(f.LeadID) != database.UUID(lead) {
		member, err := w.Queries.IsOrgMemberOfTeam(ctx, db.IsOrgMemberOfTeamParams{TeamID: w.Team, UserID: *f.LeadID})
		if err != nil {
			return err
		}
		if !member {
			return errLead
		}
	}
	return checkName(ctx, w, *f.Name, teams)
}

func checkName(ctx context.Context, w changefeed.Write, name string, teams []pgtype.UUID) error {
	taken, err := w.Queries.ProjectNameTaken(ctx, db.ProjectNameTakenParams{TeamIds: teams, ID: w.Item, Name: name})
	if err == nil && taken {
		return errName
	}
	return err
}

// begin locks the project and then all of its teams in order, because an edit is recorded in
// each of them. The added team is one that is not part of the project yet. The teams it
// returns are the project's own.
func begin(ctx context.Context, q *db.Queries, op changefeed.Operation, added ...pgtype.UUID) (w changefeed.Write, replayed bool, teams []pgtype.UUID, err error) {
	if err := changefeed.RequireMember(ctx, q, op.Team, op.Actor); err != nil {
		return w, false, nil, err
	}
	if err := q.LockProject(ctx, op.Item); err != nil {
		return w, false, nil, err
	}
	if teams, err = q.ListProjectTeams(ctx, op.Item); err != nil {
		return w, false, nil, err
	}
	member := slices.Contains(teams, op.Team)
	locked := []pgtype.UUID{op.Team}
	if member {
		locked = slices.Concat(teams, added)
	}
	if _, err := q.LockTeams(ctx, locked); err != nil {
		return w, false, nil, err
	}
	w, replayed, err = changefeed.Begin(ctx, q, op)
	if err == nil && !replayed && !member {
		err = changefeed.ErrItemGone
	}
	return w, replayed, teams, err
}

// record tells every team about the project. The team in the request keeps the operation's
// ID, and that is where a repeated request is found.
func record(ctx context.Context, w changefeed.Write, teams []pgtype.UUID) error {
	for _, team := range teams {
		if team == w.Team {
			continue
		}
		if _, err := changefeed.RecordItems(ctx, w.Queries, team, w.Actor, Kind, []pgtype.UUID{w.Item}); err != nil {
			return err
		}
	}
	return w.Record(ctx)
}

// recordTasks sends the project's tasks again, because each carries its name.
func recordTasks(ctx context.Context, w changefeed.Write, teams []pgtype.UUID) error {
	for _, team := range teams {
		ids, err := w.Queries.ListProjectTasks(ctx, db.ListProjectTasksParams{TeamID: team, ProjectID: w.Item})
		if err != nil {
			return err
		}
		if err := tasks.RecordChanges(ctx, w.Queries, team, w.Actor, ids); err != nil {
			return err
		}
	}
	return nil
}

func (s *Service) Update(ctx context.Context, op changefeed.Operation, edit func(*Fields) error) (project *Project, err error) {
	err = database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		w, replayed, teams, err := begin(ctx, q, op)
		if err != nil {
			return err
		}
		if project, err = find(ctx, w); err != nil || replayed {
			return err
		}
		if err := update(ctx, w, project, teams, edit); err != nil {
			return err
		}
		project, err = find(ctx, w)
		return err
	})
	return project, err
}

func update(ctx context.Context, w changefeed.Write, current *Project, teams []pgtype.UUID, edit func(*Fields) error) error {
	f, name := current.Fields, *current.Name
	var lead *pgtype.UUID
	if f.LeadID != nil {
		id := *f.LeadID
		lead = &id
	}
	if err := edit(&f); err != nil {
		return err
	}
	if !f.clean() {
		return httpapi.BadInput
	}
	if err := check(ctx, w, f, teams, lead); err != nil {
		return err
	}
	if err := w.Queries.UpdateProject(ctx, db.UpdateProjectParams{ID: w.Item, Name: *f.Name, Description: *f.Description, Status: *f.Status,
		LeadID: database.UUID(f.LeadID), StartOn: database.Date(f.StartOn), TargetOn: database.Date(f.TargetOn)}); err != nil {
		return err
	}
	if *f.Name != name {
		if err := recordTasks(ctx, w, teams); err != nil {
			return err
		}
	}
	return record(ctx, w, teams)
}

// Delete keeps the tasks and only takes the project off them.
func (s *Service) Delete(ctx context.Context, op changefeed.Operation) error {
	return database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		w, replayed, teams, err := begin(ctx, q, op)
		if err != nil || replayed {
			return err
		}
		if err := changefeed.RequireManager(ctx, q, w.Team, w.Actor); err != nil {
			return err
		}
		if err := recordTasks(ctx, w, teams); err != nil {
			return err
		}
		if err := q.DeleteProject(ctx, w.Item); err != nil {
			return err
		}
		return record(ctx, w, teams)
	})
}

// Named implements tasks.Projects.
type Named struct{}

// Named belongs to the save of a task, so the caller already holds the team's lock.
func (Named) Named(ctx context.Context, w changefeed.Write, name string) (pgtype.UUID, error) {
	id, err := w.Queries.FindProjectByName(ctx, db.FindProjectByNameParams{TeamID: w.Team, Name: name})
	if !errors.Is(err, pgx.ErrNoRows) {
		return id, err
	}
	if id, err = w.Queries.AddProjectNamed(ctx, db.AddProjectNamedParams{TeamID: w.Team, Name: name}); err != nil {
		return id, err
	}
	_, err = changefeed.RecordItems(ctx, w.Queries, w.Team, w.Actor, Kind, []pgtype.UUID{id})
	return id, err
}
