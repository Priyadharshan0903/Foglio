-- +goose Up
ALTER TABLE teams ADD COLUMN last_seq bigint NOT NULL DEFAULT 0 CHECK (last_seq >= 0);

CREATE TABLE statuses (
    team_id uuid NOT NULL REFERENCES teams ON DELETE CASCADE,
    id text NOT NULL CHECK (length(id) BETWEEN 1 AND 80),
    name text NOT NULL CHECK (length(btrim(name)) BETWEEN 1 AND 80),
    category text NOT NULL CHECK (category IN ('backlog', 'todo', 'inProgress', 'done')),
    position integer NOT NULL CHECK (position >= 0),
    PRIMARY KEY (team_id, id)
);
INSERT INTO statuses (team_id, id, name, category, position)
SELECT t.id, s.id, s.name, s.category, s.position
FROM teams t CROSS JOIN (VALUES
    ('backlog', 'Backlog', 'backlog', 0), ('todo', 'To do', 'todo', 1),
    ('in_progress', 'In progress', 'inProgress', 2), ('done', 'Done', 'done', 3)
) AS s (id, name, category, position);

-- New teams get the same columns from a trigger, so a team also has them when the
-- previous server version creates it after this migration has run.
-- +goose StatementBegin
CREATE FUNCTION add_default_statuses() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO statuses (team_id, id, name, category, position) VALUES
        (NEW.id, 'backlog', 'Backlog', 'backlog', 0), (NEW.id, 'todo', 'To do', 'todo', 1),
        (NEW.id, 'in_progress', 'In progress', 'inProgress', 2), (NEW.id, 'done', 'Done', 'done', 3);
    RETURN NULL;
END;
$$;
-- +goose StatementEnd
CREATE TRIGGER add_default_statuses AFTER INSERT ON teams
    FOR EACH ROW EXECUTE FUNCTION add_default_statuses();

CREATE TABLE tasks (
    team_id uuid NOT NULL REFERENCES teams ON DELETE CASCADE,
    id uuid NOT NULL,
    ticket_number bigint NOT NULL CHECK (ticket_number > 0),
    title text NOT NULL CHECK (length(btrim(title)) BETWEEN 1 AND 500),
    description text NOT NULL DEFAULT '',
    description_version bigint NOT NULL DEFAULT 1,
    status_id text NOT NULL,
    rank text NOT NULL CHECK (rank ~ '^[0-9A-Za-z]{1,64}$'),
    type text NOT NULL CHECK (type IN ('story', 'task', 'bug')),
    priority integer NOT NULL CHECK (priority BETWEEN 0 AND 4),
    project text,
    assignee_id uuid REFERENCES users ON DELETE SET NULL,
    labels text[] NOT NULL DEFAULT '{}',
    due_at timestamptz,
    estimate integer CHECK (estimate >= 0),
    parent_id uuid,
    version bigint NOT NULL DEFAULT 1,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    completed_at timestamptz,
    PRIMARY KEY (team_id, id),
    UNIQUE (team_id, ticket_number),
    CHECK (parent_id <> id),
    FOREIGN KEY (team_id, status_id) REFERENCES statuses (team_id, id),
    FOREIGN KEY (team_id, parent_id) REFERENCES tasks (team_id, id) ON DELETE SET NULL (parent_id)
);
CREATE INDEX tasks_by_parent ON tasks (team_id, parent_id) WHERE parent_id IS NOT NULL;

-- Both sides share team_id, so a task cannot be blocked by another team's task.
CREATE TABLE task_blocks (
    team_id uuid NOT NULL,
    task_id uuid NOT NULL,
    blocked_by uuid NOT NULL,
    PRIMARY KEY (team_id, task_id, blocked_by),
    CHECK (task_id <> blocked_by),
    FOREIGN KEY (team_id, task_id) REFERENCES tasks (team_id, id) ON DELETE CASCADE,
    FOREIGN KEY (team_id, blocked_by) REFERENCES tasks (team_id, id) ON DELETE CASCADE
);
CREATE INDEX task_blocks_by_blocker ON task_blocks (team_id, blocked_by);

-- entity_id has no foreign key: the rows of a deleted item are how other Macs
-- learn that it is gone.
CREATE TABLE changes (
    team_id uuid NOT NULL REFERENCES teams ON DELETE CASCADE,
    seq bigint NOT NULL,
    kind text NOT NULL CHECK (kind IN ('task')),
    entity_id uuid NOT NULL,
    op_id uuid,
    actor_id uuid REFERENCES users ON DELETE SET NULL,
    occurred_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (team_id, seq),
    UNIQUE (team_id, op_id)
);
CREATE INDEX changes_by_entity ON changes (team_id, kind, entity_id, seq DESC);

-- +goose Down
DROP TRIGGER add_default_statuses ON teams;
DROP FUNCTION add_default_statuses();
DROP TABLE changes;
DROP TABLE task_blocks;
DROP TABLE tasks;
DROP TABLE statuses;
ALTER TABLE teams DROP COLUMN last_seq;
