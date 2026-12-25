-- +goose Up
CREATE TABLE notes (
    team_id uuid NOT NULL REFERENCES teams ON DELETE CASCADE,
    id uuid NOT NULL,
    title text NOT NULL,
    body text NOT NULL,
    body_version bigint NOT NULL DEFAULT 1,
    folder text NOT NULL CHECK (length(btrim(folder)) BETWEEN 1 AND 120),
    pin text,
    conflict_of uuid,
    version bigint NOT NULL DEFAULT 1,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    trashed_at timestamptz,
    PRIMARY KEY (team_id, id),
    FOREIGN KEY (team_id, conflict_of) REFERENCES notes (team_id, id) ON DELETE SET NULL (conflict_of)
);
CREATE INDEX notes_by_conflict ON notes (team_id, conflict_of) WHERE conflict_of IS NOT NULL;

ALTER TABLE changes DROP CONSTRAINT changes_kind_check;
ALTER TABLE changes ADD CONSTRAINT changes_kind_check CHECK (kind IN ('task', 'note'));

-- +goose Down
DELETE FROM changes WHERE kind = 'note';
ALTER TABLE changes DROP CONSTRAINT changes_kind_check;
ALTER TABLE changes ADD CONSTRAINT changes_kind_check CHECK (kind IN ('task'));
DROP TABLE notes;
