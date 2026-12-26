-- name: AddTaskEvents :exec
INSERT INTO task_events (team_id, seq, field, old_value, new_value)
SELECT sqlc.arg(team_id), sqlc.arg(seq), unnest(sqlc.arg(fields)::text[]), unnest(sqlc.arg(old_values)::jsonb[]), unnest(sqlc.arg(new_values)::jsonb[]);

-- name: ListTicketNumbers :many
SELECT id, ticket_number FROM tasks WHERE team_id = sqlc.arg(team_id) AND id = ANY(sqlc.arg(ids)::uuid[]);

-- name: ListTaskHistory :many
-- A task's first change is its creation. Later ones without events, such as a move within
-- a column or news about a pull request, are left out.
WITH creation AS (
    SELECT min(seq) AS seq FROM changes
    WHERE team_id = sqlc.arg(team_id) AND kind = 'task' AND entity_id = sqlc.arg(task_id)
)
SELECT c.seq, c.actor_id, c.occurred_at, (c.seq = creation.seq)::boolean AS created,
    (SELECT coalesce(jsonb_agg(jsonb_build_object('field', e.field, 'old', e.old_value, 'new', e.new_value) ORDER BY e.field), '[]')
     FROM task_events e WHERE e.team_id = c.team_id AND e.seq = c.seq)::jsonb AS events
FROM changes c CROSS JOIN creation
WHERE c.team_id = sqlc.arg(team_id) AND c.kind = 'task' AND c.entity_id = sqlc.arg(task_id)
  AND (sqlc.narg(before)::bigint IS NULL OR c.seq < sqlc.narg(before))
  AND (c.seq = creation.seq OR EXISTS (SELECT 1 FROM task_events e WHERE e.team_id = c.team_id AND e.seq = c.seq))
ORDER BY c.seq DESC LIMIT sqlc.arg(page_size);

-- name: TaskExists :one
SELECT EXISTS (SELECT 1 FROM tasks WHERE team_id = $1 AND id = $2);

-- name: DeleteTaskEvents :exec
DELETE FROM task_events e USING changes c
WHERE c.team_id = sqlc.arg(team_id) AND c.kind = 'task' AND c.entity_id = sqlc.arg(task_id)
  AND e.team_id = c.team_id AND e.seq = c.seq;

-- name: AddEventToTasks :exec
-- The same event for each of these changes.
INSERT INTO task_events (team_id, seq, field, old_value, new_value)
SELECT sqlc.arg(team_id), unnest(sqlc.arg(seqs)::bigint[]), sqlc.arg(field), sqlc.arg(old_value)::jsonb, sqlc.arg(new_value)::jsonb;
