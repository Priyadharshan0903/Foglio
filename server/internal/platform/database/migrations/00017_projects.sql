-- +goose Up
CREATE TABLE projects (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organizations ON DELETE CASCADE,
    name text NOT NULL CHECK (length(btrim(name)) BETWEEN 1 AND 120),
    description text NOT NULL DEFAULT '',
    status text NOT NULL DEFAULT 'backlog' CHECK (status IN ('backlog', 'planned', 'started', 'paused', 'completed', 'canceled')),
    lead_id uuid REFERENCES users ON DELETE SET NULL,
    start_on date,
    target_on date,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    CHECK (target_on >= start_on),
    UNIQUE (org_id, id)
);

-- Both foreign keys share org_id, so a team cannot join another organization's project.
CREATE TABLE project_teams (
    org_id uuid NOT NULL,
    project_id uuid NOT NULL,
    team_id uuid NOT NULL,
    PRIMARY KEY (team_id, project_id),
    FOREIGN KEY (org_id, project_id) REFERENCES projects (org_id, id) ON DELETE CASCADE,
    FOREIGN KEY (org_id, team_id) REFERENCES teams (org_id, id) ON DELETE CASCADE
);
CREATE INDEX project_teams_by_project ON project_teams (project_id);

ALTER TABLE tasks ADD COLUMN project_id uuid;
ALTER TABLE tasks ADD CONSTRAINT tasks_project_fkey FOREIGN KEY (team_id, project_id)
    REFERENCES project_teams (team_id, project_id) ON DELETE SET NULL (project_id);
CREATE INDEX tasks_by_project ON tasks (team_id, project_id) WHERE project_id IS NOT NULL;

-- One project for each name in each team. The same name in two teams can mean two projects,
-- so they are not merged. tasks.project stays until a later migration removes it, but is not
-- used anymore.
WITH spelled AS (
    SELECT t.team_id, btrim(t.project) AS name, count(*) AS uses FROM tasks t WHERE btrim(t.project) <> '' GROUP BY 1, 2
), named AS MATERIALIZED (
    SELECT gen_random_uuid() AS id, picked.team_id, teams.org_id, picked.name
    FROM (SELECT DISTINCT ON (team_id, lower(name)) team_id, name FROM spelled ORDER BY team_id, lower(name), uses DESC, name) picked
    JOIN teams ON teams.id = picked.team_id
), added AS (
    INSERT INTO projects (id, org_id, name) SELECT id, org_id, name FROM named
), joined AS (
    INSERT INTO project_teams (org_id, project_id, team_id) SELECT org_id, id, team_id FROM named
)
UPDATE tasks t SET project_id = named.id FROM named
WHERE t.team_id = named.team_id AND lower(btrim(t.project)) = lower(named.name);

ALTER TABLE changes DROP CONSTRAINT changes_kind_check;
ALTER TABLE changes ADD CONSTRAINT changes_kind_check CHECK (kind IN ('task', 'note', 'status', 'label', 'project'));

-- +goose Down
DELETE FROM changes WHERE kind = 'project';
ALTER TABLE changes DROP CONSTRAINT changes_kind_check;
ALTER TABLE changes ADD CONSTRAINT changes_kind_check CHECK (kind IN ('task', 'note', 'status', 'label'));
UPDATE tasks t SET project = (SELECT p.name FROM projects p WHERE p.id = t.project_id);
ALTER TABLE tasks DROP COLUMN project_id;
DROP TABLE project_teams;
DROP TABLE projects;
