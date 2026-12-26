-- +goose Up
ALTER TABLE tasks ADD COLUMN trashed_at timestamptz;
CREATE INDEX tasks_in_trash ON tasks (team_id, trashed_at DESC) WHERE trashed_at IS NOT NULL;

-- +goose Down
-- Without the column, tasks in the trash would come back as normal cards.
DELETE FROM tasks WHERE trashed_at IS NOT NULL;
ALTER TABLE tasks DROP COLUMN trashed_at;
