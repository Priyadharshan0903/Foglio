-- name: ListStatuses :many
SELECT id, name, category, color FROM statuses WHERE team_id = sqlc.arg(team_id) ORDER BY position, id;

-- name: AddStatus :exec
-- OrderStatuses gives it its place.
INSERT INTO statuses (team_id, id, name, category, color, position)
VALUES (sqlc.arg(team_id), sqlc.arg(id), sqlc.arg(name), sqlc.arg(category), sqlc.narg(color), 0);

-- name: UpdateStatus :exec
UPDATE statuses SET name = sqlc.arg(name), color = sqlc.narg(color) WHERE team_id = sqlc.arg(team_id) AND id = sqlc.arg(id);

-- name: OrderStatuses :exec
UPDATE statuses SET position = array_position(sqlc.arg(ids)::text[], id) - 1
WHERE team_id = sqlc.arg(team_id) AND id = ANY(sqlc.arg(ids)::text[]);

-- name: DeleteStatus :exec
DELETE FROM statuses WHERE team_id = sqlc.arg(team_id) AND id = sqlc.arg(id);

-- name: StatusHasTasks :one
SELECT EXISTS (SELECT 1 FROM tasks WHERE team_id = sqlc.arg(team_id) AND status_id = sqlc.arg(status_id));

-- name: MoveStatusTasks :many
-- The same dates as UpdateTask, for every task in the status, including the trash.
WITH picked AS (
    SELECT s.category FROM statuses s WHERE s.team_id = sqlc.arg(team_id) AND s.id = sqlc.arg(new_status)::text
)
UPDATE tasks t SET status_id = sqlc.arg(new_status)::text,
    started_at = coalesce(t.started_at, CASE WHEN (SELECT category FROM picked) = 'inProgress' THEN now() END),
    completed_at = CASE WHEN (SELECT category FROM picked) = 'done' THEN coalesce(t.completed_at, now()) END,
    canceled_at = CASE WHEN (SELECT category FROM picked) = 'canceled' THEN coalesce(t.canceled_at, now()) END,
    version = t.version + 1, updated_at = now()
WHERE t.team_id = sqlc.arg(team_id) AND t.status_id = sqlc.arg(old_status)
RETURNING t.id;
