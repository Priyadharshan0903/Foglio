-- name: ListTeamProjects :many
SELECT p.id FROM projects p JOIN project_teams pt ON pt.project_id = p.id
WHERE pt.team_id = sqlc.arg(team_id) ORDER BY lower(p.name), p.id;

-- name: GetProjects :many
-- Only projects that the team is part of.
SELECT p.id, p.name, p.description, p.status, p.lead_id, p.start_on, p.target_on, p.created_at, p.updated_at,
    ARRAY(SELECT o.team_id FROM project_teams o WHERE o.project_id = p.id ORDER BY o.team_id)::uuid[] AS team_ids
FROM projects p JOIN project_teams pt ON pt.project_id = p.id
WHERE pt.team_id = sqlc.arg(team_id) AND p.id = ANY(sqlc.arg(ids)::uuid[]);

-- name: FindProjectByName :one
SELECT p.id FROM projects p JOIN project_teams pt ON pt.project_id = p.id
WHERE pt.team_id = sqlc.arg(team_id) AND lower(p.name) = lower(sqlc.arg(name)::text)
ORDER BY p.created_at, p.id LIMIT 1;

-- name: ProjectNameTaken :one
-- A task names its project, so no team can have two projects with one name.
SELECT EXISTS (
    SELECT 1 FROM projects p JOIN project_teams pt ON pt.project_id = p.id
    WHERE pt.team_id = ANY(sqlc.arg(team_ids)::uuid[]) AND p.id <> sqlc.arg(id) AND lower(p.name) = lower(sqlc.arg(name)::text)
);

-- name: LockProject :exec
-- Keeps the project's teams as they are until the transaction ends. It comes before the
-- locks on those teams.
SELECT id FROM projects WHERE id = sqlc.arg(id) FOR NO KEY UPDATE;

-- name: ListProjectTeams :many
SELECT team_id FROM project_teams WHERE project_id = sqlc.arg(id) ORDER BY team_id;

-- name: ProjectExists :one
SELECT EXISTS (SELECT 1 FROM projects WHERE id = sqlc.arg(id));

-- name: AddProject :exec
WITH added AS (
    INSERT INTO projects (id, org_id, name, description, status, lead_id, start_on, target_on)
    SELECT sqlc.arg(id), t.org_id, sqlc.arg(name), sqlc.arg(description), sqlc.arg(status), sqlc.narg(lead_id), sqlc.narg(start_on), sqlc.narg(target_on)
    FROM teams t WHERE t.id = sqlc.arg(team_id)
    RETURNING org_id, id
)
INSERT INTO project_teams (org_id, project_id, team_id) SELECT org_id, id, sqlc.arg(team_id) FROM added;

-- name: AddProjectNamed :one
WITH added AS (
    INSERT INTO projects (org_id, name) SELECT t.org_id, sqlc.arg(name) FROM teams t WHERE t.id = sqlc.arg(team_id)
    RETURNING org_id, id
)
INSERT INTO project_teams (org_id, project_id, team_id) SELECT org_id, id, sqlc.arg(team_id) FROM added
RETURNING project_id;

-- name: UpdateProject :exec
UPDATE projects SET name = sqlc.arg(name), description = sqlc.arg(description), status = sqlc.arg(status),
    lead_id = sqlc.narg(lead_id), start_on = sqlc.narg(start_on), target_on = sqlc.narg(target_on), updated_at = now()
WHERE id = sqlc.arg(id);

-- name: DeleteProject :exec
DELETE FROM projects WHERE id = sqlc.arg(id);

-- name: AddProjectTeam :execrows
-- Nothing is added when the team belongs to another organization.
INSERT INTO project_teams (org_id, project_id, team_id)
SELECT p.org_id, p.id, t.id FROM projects p JOIN teams t ON t.org_id = p.org_id
WHERE p.id = sqlc.arg(id) AND t.id = sqlc.arg(team_id)
ON CONFLICT DO NOTHING;

-- name: RemoveProjectTeam :exec
DELETE FROM project_teams WHERE project_id = sqlc.arg(id) AND team_id = sqlc.arg(team_id);

-- name: TouchProject :exec
UPDATE projects SET updated_at = now() WHERE id = sqlc.arg(id);

-- name: ListProjectTasks :many
SELECT id FROM tasks WHERE team_id = sqlc.arg(team_id) AND project_id = sqlc.arg(project_id);

-- name: IsOrgMemberOfTeam :one
-- Whether the person is in the organization that the team belongs to.
SELECT EXISTS (
    SELECT 1 FROM teams t JOIN org_members m ON m.org_id = t.org_id
    WHERE t.id = sqlc.arg(team_id) AND m.user_id = sqlc.arg(user_id)
);
