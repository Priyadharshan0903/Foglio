-- +goose Up
ALTER TABLE statuses ADD COLUMN color text CHECK (color ~ '^#[0-9a-f]{6}$');
ALTER TABLE statuses DROP CONSTRAINT statuses_category_check;
ALTER TABLE statuses ADD CONSTRAINT statuses_category_check
    CHECK (category IN ('backlog', 'todo', 'inProgress', 'done', 'canceled'));
CREATE UNIQUE INDEX statuses_by_name ON statuses (team_id, lower(name));

ALTER TABLE changes DROP CONSTRAINT changes_kind_check;
ALTER TABLE changes ADD CONSTRAINT changes_kind_check CHECK (kind IN ('task', 'note', 'status'));

-- +goose Down
DELETE FROM changes WHERE kind = 'status';
ALTER TABLE changes DROP CONSTRAINT changes_kind_check;
ALTER TABLE changes ADD CONSTRAINT changes_kind_check CHECK (kind IN ('task', 'note'));
DROP INDEX statuses_by_name;
UPDATE statuses SET category = 'done' WHERE category = 'canceled';
ALTER TABLE statuses DROP CONSTRAINT statuses_category_check;
ALTER TABLE statuses ADD CONSTRAINT statuses_category_check CHECK (category IN ('backlog', 'todo', 'inProgress', 'done'));
ALTER TABLE statuses DROP COLUMN color;
