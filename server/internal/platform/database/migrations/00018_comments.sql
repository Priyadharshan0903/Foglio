-- +goose Up
CREATE TABLE comments (
    team_id uuid NOT NULL,
    id uuid NOT NULL,
    task_id uuid NOT NULL,
    parent_id uuid,
    author_id uuid REFERENCES users ON DELETE SET NULL,
    body text NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    edited_at timestamptz,
    resolved_at timestamptz,
    deleted_at timestamptz,
    PRIMARY KEY (team_id, id),
    -- Lets a reply share task_id with the comment it answers.
    UNIQUE (team_id, task_id, id),
    CHECK (parent_id IS NULL OR resolved_at IS NULL),
    CHECK (deleted_at IS NULL OR body = ''),
    FOREIGN KEY (team_id, task_id) REFERENCES tasks (team_id, id) ON DELETE CASCADE,
    FOREIGN KEY (team_id, task_id, parent_id) REFERENCES comments (team_id, task_id, id) ON DELETE CASCADE
);
CREATE INDEX comments_by_task ON comments (team_id, task_id, created_at, id);
CREATE INDEX comments_by_parent ON comments (team_id, task_id, parent_id) WHERE parent_id IS NOT NULL;
CREATE INDEX comments_by_author ON comments (author_id);

ALTER TABLE changes DROP CONSTRAINT changes_kind_check;
ALTER TABLE changes ADD CONSTRAINT changes_kind_check CHECK (kind IN ('task', 'note', 'status', 'label', 'project', 'comment'));

-- +goose Down
DELETE FROM changes WHERE kind = 'comment';
ALTER TABLE changes DROP CONSTRAINT changes_kind_check;
ALTER TABLE changes ADD CONSTRAINT changes_kind_check CHECK (kind IN ('task', 'note', 'status', 'label', 'project'));
DROP TABLE comments;
