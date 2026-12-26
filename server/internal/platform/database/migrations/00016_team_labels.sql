-- +goose Up
CREATE TABLE labels (
    team_id uuid NOT NULL REFERENCES teams ON DELETE CASCADE,
    id uuid NOT NULL DEFAULT gen_random_uuid(),
    name text NOT NULL CHECK (length(btrim(name)) BETWEEN 1 AND 80),
    color text CHECK (color ~ '^#[0-9a-f]{6}$'),
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (team_id, id)
);
CREATE UNIQUE INDEX labels_by_name ON labels (team_id, lower(name));

-- Both foreign keys share team_id, so a task cannot use another team's label.
CREATE TABLE task_labels (
    team_id uuid NOT NULL,
    task_id uuid NOT NULL,
    label_id uuid NOT NULL,
    position integer NOT NULL,
    PRIMARY KEY (team_id, task_id, label_id),
    FOREIGN KEY (team_id, task_id) REFERENCES tasks (team_id, id) ON DELETE CASCADE,
    FOREIGN KEY (team_id, label_id) REFERENCES labels (team_id, id) ON DELETE CASCADE
);
CREATE INDEX task_labels_by_label ON task_labels (team_id, label_id);

-- One label for each name, spelled the way most tasks spell it. tasks.labels stays until a
-- later migration removes it, but is not used anymore.
INSERT INTO labels (team_id, name)
SELECT DISTINCT ON (team_id, lower(name)) team_id, name
FROM (SELECT t.team_id, btrim(n) AS name, count(*) AS uses FROM tasks t CROSS JOIN unnest(t.labels) AS n GROUP BY 1, 2) used
WHERE name <> ''
ORDER BY team_id, lower(name), uses DESC, name;

INSERT INTO task_labels (team_id, task_id, label_id, position)
SELECT t.team_id, t.id, l.id, min(n.place)
FROM tasks t CROSS JOIN unnest(t.labels) WITH ORDINALITY AS n (name, place)
JOIN labels l ON l.team_id = t.team_id AND lower(l.name) = lower(btrim(n.name))
GROUP BY t.team_id, t.id, l.id;

ALTER TABLE changes DROP CONSTRAINT changes_kind_check;
ALTER TABLE changes ADD CONSTRAINT changes_kind_check CHECK (kind IN ('task', 'note', 'status', 'label'));

-- +goose Down
DELETE FROM changes WHERE kind = 'label';
ALTER TABLE changes DROP CONSTRAINT changes_kind_check;
ALTER TABLE changes ADD CONSTRAINT changes_kind_check CHECK (kind IN ('task', 'note', 'status'));
UPDATE tasks t SET labels = ARRAY(SELECT l.name FROM task_labels tl JOIN labels l ON l.team_id = tl.team_id AND l.id = tl.label_id
    WHERE tl.team_id = t.team_id AND tl.task_id = t.id ORDER BY tl.position);
DROP TABLE task_labels;
DROP TABLE labels;
