-- +goose Up
-- Two tasks have one relation at most, whichever of them it is stored on. This replaces
-- task_blocks, which a later migration removes.
CREATE TABLE task_relations (
    team_id uuid NOT NULL,
    task_id uuid NOT NULL,
    related_id uuid NOT NULL,
    kind text NOT NULL CHECK (kind IN ('blocked_by', 'relates_to', 'duplicates')),
    PRIMARY KEY (team_id, task_id, related_id),
    CHECK (task_id <> related_id),
    FOREIGN KEY (team_id, task_id) REFERENCES tasks (team_id, id) ON DELETE CASCADE,
    FOREIGN KEY (team_id, related_id) REFERENCES tasks (team_id, id) ON DELETE CASCADE
);
CREATE UNIQUE INDEX task_relations_by_pair ON task_relations (team_id, least(task_id, related_id), greatest(task_id, related_id));
CREATE INDEX task_relations_by_related ON task_relations (team_id, related_id);

INSERT INTO task_relations (team_id, task_id, related_id, kind)
SELECT team_id, task_id, blocked_by, 'blocked_by' FROM task_blocks;

-- +goose Down
DELETE FROM task_blocks;
INSERT INTO task_blocks (team_id, task_id, blocked_by)
SELECT team_id, task_id, related_id FROM task_relations WHERE kind = 'blocked_by';
DROP TABLE task_relations;
