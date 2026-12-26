-- +goose Up
-- Both dates are included. They are calendar days, so each Mac works out in its own time
-- zone whether a cycle is running.
CREATE TABLE cycles (
    team_id uuid NOT NULL REFERENCES teams ON DELETE CASCADE,
    id uuid NOT NULL,
    number integer NOT NULL CHECK (number > 0),
    name text CHECK (length(btrim(name)) BETWEEN 1 AND 80),
    starts_on date NOT NULL,
    ends_on date NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (team_id, id),
    UNIQUE (team_id, number),
    CHECK (ends_on >= starts_on)
);

ALTER TABLE tasks ADD COLUMN cycle_id uuid;
ALTER TABLE tasks ADD CONSTRAINT tasks_cycle_fkey FOREIGN KEY (team_id, cycle_id)
    REFERENCES cycles (team_id, id) ON DELETE SET NULL (cycle_id);
CREATE INDEX tasks_by_cycle ON tasks (team_id, cycle_id) WHERE cycle_id IS NOT NULL;

ALTER TABLE changes DROP CONSTRAINT changes_kind_check;
ALTER TABLE changes ADD CONSTRAINT changes_kind_check CHECK (kind IN ('task', 'note', 'status', 'label', 'project', 'comment', 'cycle'));

-- +goose Down
DELETE FROM changes WHERE kind = 'cycle';
ALTER TABLE changes DROP CONSTRAINT changes_kind_check;
ALTER TABLE changes ADD CONSTRAINT changes_kind_check CHECK (kind IN ('task', 'note', 'status', 'label', 'project', 'comment'));
ALTER TABLE tasks DROP COLUMN cycle_id;
DROP TABLE cycles;
