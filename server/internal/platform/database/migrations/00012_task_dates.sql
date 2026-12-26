-- +goose Up
-- A due date is a day. due_at stays until every Mac sends due_on, and the server keeps the
-- two together.
ALTER TABLE tasks
    ADD COLUMN created_by uuid REFERENCES users ON DELETE SET NULL,
    ADD COLUMN started_at timestamptz,
    ADD COLUMN canceled_at timestamptz,
    ADD COLUMN due_on date;
ALTER TABLE notes ADD COLUMN created_by uuid REFERENCES users ON DELETE SET NULL;

-- A Mac sent the start of the day in its own time zone, so the nearest midnight in UTC is
-- the day that was meant.
-- +goose StatementBegin
CREATE FUNCTION due_day(due_at timestamptz) RETURNS date LANGUAGE sql IMMUTABLE STRICT AS $$
    SELECT least((due_at AT TIME ZONE 'UTC' + interval '12 hours')::date, date '9999-12-31');
$$;
-- +goose StatementEnd

UPDATE tasks t SET due_on = due_day(t.due_at),
    created_by = (SELECT c.actor_id FROM changes c
                  WHERE c.team_id = t.team_id AND c.kind = 'task' AND c.entity_id = t.id ORDER BY c.seq LIMIT 1);
UPDATE notes n SET
    created_by = (SELECT c.actor_id FROM changes c
                  WHERE c.team_id = n.team_id AND c.kind = 'note' AND c.entity_id = n.id ORDER BY c.seq LIMIT 1);

-- The previous server version knows only due_at. Without this, a due date that it changes
-- or clears after the migration would come back.
-- +goose StatementBegin
CREATE FUNCTION keep_due_day() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        NEW.due_on := coalesce(NEW.due_on, due_day(NEW.due_at));
    ELSIF NEW.due_at IS DISTINCT FROM OLD.due_at AND NEW.due_on IS NOT DISTINCT FROM OLD.due_on THEN
        NEW.due_on := due_day(NEW.due_at);
    END IF;
    RETURN NEW;
END;
$$;
-- +goose StatementEnd
CREATE TRIGGER keep_due_day BEFORE INSERT OR UPDATE ON tasks
    FOR EACH ROW EXECUTE FUNCTION keep_due_day();

-- +goose Down
DROP TRIGGER keep_due_day ON tasks;
DROP FUNCTION keep_due_day();
DROP FUNCTION due_day(timestamptz);
ALTER TABLE notes DROP COLUMN created_by;
ALTER TABLE tasks DROP COLUMN created_by, DROP COLUMN started_at, DROP COLUMN canceled_at, DROP COLUMN due_on;
