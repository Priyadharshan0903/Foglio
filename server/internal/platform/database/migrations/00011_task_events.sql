-- +goose Up
-- One row for each field that an edit changed. Who did it, when and to which task is in
-- changes. An empty value means that the field had none, or that only the fact is kept.
CREATE TABLE task_events (
    team_id uuid NOT NULL,
    seq bigint NOT NULL,
    field text NOT NULL CHECK (length(field) BETWEEN 1 AND 40),
    old_value jsonb,
    new_value jsonb,
    PRIMARY KEY (team_id, seq, field),
    FOREIGN KEY (team_id, seq) REFERENCES changes (team_id, seq) ON DELETE CASCADE
);

-- +goose Down
DROP TABLE task_events;
