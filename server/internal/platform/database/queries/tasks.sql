-- name: ListTasks :many
-- A task never shows a parent or related task that is in the trash. The link is kept, so it is
-- back when that task is restored.
SELECT t.id, t.ticket_number, t.title, t.description, t.description_version, t.status_id, t.rank, t.type,
    t.priority, t.project_id, pj.name AS project, t.assignee_id,
    ARRAY(SELECT l.name FROM task_labels tl JOIN labels l ON l.team_id = tl.team_id AND l.id = tl.label_id
          WHERE tl.team_id = t.team_id AND tl.task_id = t.id ORDER BY tl.position, l.id)::text[] AS labels,
    t.due_at, t.due_on, t.estimate,
    (SELECT p.id FROM tasks p WHERE p.team_id = t.team_id AND p.id = t.parent_id AND p.trashed_at IS NULL) AS parent_id,
    t.version, t.created_by, t.created_at, t.updated_at, t.started_at, t.completed_at, t.canceled_at, t.trashed_at,
    ARRAY(SELECT r.related_id FROM task_relations r JOIN tasks o ON o.team_id = r.team_id AND o.id = r.related_id
          WHERE r.team_id = t.team_id AND r.task_id = t.id AND r.kind = 'blocked_by' AND o.trashed_at IS NULL
          ORDER BY r.related_id)::uuid[] AS blocked_by,
    ARRAY(SELECT r.related_id FROM task_relations r JOIN tasks o ON o.team_id = r.team_id AND o.id = r.related_id
          WHERE r.team_id = t.team_id AND r.task_id = t.id AND r.kind = 'relates_to' AND o.trashed_at IS NULL
          ORDER BY r.related_id)::uuid[] AS relates_to,
    ARRAY(SELECT r.related_id FROM task_relations r JOIN tasks o ON o.team_id = r.team_id AND o.id = r.related_id
          WHERE r.team_id = t.team_id AND r.task_id = t.id AND r.kind = 'duplicates' AND o.trashed_at IS NULL
          ORDER BY r.related_id)::uuid[] AS duplicates,
    t.cycle_id
FROM tasks t LEFT JOIN projects pj ON pj.id = t.project_id
WHERE t.team_id = sqlc.arg(team_id) AND t.id = ANY(sqlc.arg(ids)::uuid[]) AND (t.trashed_at IS NOT NULL) = sqlc.arg(trashed)::boolean;

-- name: CreateTask :exec
WITH ticket AS (
    UPDATE teams SET last_number = last_number + 1 WHERE teams.id = sqlc.arg(team_id) RETURNING last_number
), picked AS (
    SELECT s.category FROM statuses s WHERE s.team_id = sqlc.arg(team_id) AND s.id = sqlc.arg(status_id)::text
)
INSERT INTO tasks (team_id, id, ticket_number, title, description, status_id, rank, type, priority,
    project_id, assignee_id, due_at, due_on, estimate, parent_id, created_by, cycle_id, started_at, completed_at, canceled_at)
SELECT sqlc.arg(team_id), sqlc.arg(id), last_number, sqlc.arg(title), sqlc.arg(description), sqlc.arg(status_id)::text,
    sqlc.arg(rank), sqlc.arg(type), sqlc.arg(priority), sqlc.narg(project_id), sqlc.narg(assignee_id),
    sqlc.narg(due_at), sqlc.narg(due_on), sqlc.narg(estimate), sqlc.narg(parent_id), sqlc.arg(created_by), sqlc.narg(cycle_id),
    CASE WHEN (SELECT category FROM picked) = 'inProgress' THEN now() END,
    CASE WHEN (SELECT category FROM picked) = 'done' THEN now() END,
    CASE WHEN (SELECT category FROM picked) = 'canceled' THEN now() END
FROM ticket;

-- name: UpdateTask :exec
-- started_at keeps the first time. The other two are cleared when the task leaves that column.
WITH picked AS (
    SELECT s.category FROM statuses s WHERE s.team_id = sqlc.arg(team_id) AND s.id = sqlc.arg(status_id)::text
)
UPDATE tasks t SET
    title = sqlc.arg(title), description = sqlc.arg(description), status_id = sqlc.arg(status_id)::text, rank = sqlc.arg(rank),
    type = sqlc.arg(type), priority = sqlc.arg(priority), project_id = sqlc.narg(project_id), assignee_id = sqlc.narg(assignee_id),
    due_at = sqlc.narg(due_at), due_on = sqlc.narg(due_on), estimate = sqlc.narg(estimate), cycle_id = sqlc.narg(cycle_id),
    parent_id = CASE WHEN sqlc.arg(keep_parent)::boolean THEN t.parent_id ELSE sqlc.narg(parent_id) END,
    started_at = coalesce(t.started_at, CASE WHEN (SELECT category FROM picked) = 'inProgress' THEN now() END),
    completed_at = CASE WHEN (SELECT category FROM picked) = 'done' THEN coalesce(t.completed_at, now()) END,
    canceled_at = CASE WHEN (SELECT category FROM picked) = 'canceled' THEN coalesce(t.canceled_at, now()) END,
    description_version = CASE WHEN t.description = sqlc.arg(description) THEN t.description_version ELSE t.version + 1 END,
    version = t.version + 1, updated_at = now()
WHERE t.team_id = sqlc.arg(team_id) AND t.id = sqlc.arg(id);

-- name: TrashTask :execrows
UPDATE tasks SET trashed_at = now(), version = version + 1, updated_at = now()
WHERE team_id = sqlc.arg(team_id) AND id = sqlc.arg(id) AND trashed_at IS NULL;

-- name: RestoreTask :execrows
-- The parent can have become a task or bug in the meantime, and then it cannot have sub-items.
UPDATE tasks t SET trashed_at = NULL, version = t.version + 1, updated_at = now(),
    parent_id = CASE WHEN EXISTS (SELECT 1 FROM tasks p
        WHERE p.team_id = t.team_id AND p.id = t.parent_id AND p.type = 'story') THEN t.parent_id END
WHERE t.team_id = sqlc.arg(team_id) AND t.id = sqlc.arg(id) AND t.trashed_at IS NOT NULL;

-- name: DeleteTask :execrows
DELETE FROM tasks WHERE team_id = $1 AND id = $2 AND trashed_at IS NOT NULL;

-- name: ListTrash :many
SELECT id FROM tasks WHERE team_id = sqlc.arg(team_id) AND trashed_at IS NOT NULL
ORDER BY trashed_at DESC, id LIMIT sqlc.arg(page_size);

-- name: ParentRules :one
-- What the subtask rule depends on. The team lock keeps both answers true until commit.
SELECT coalesce((SELECT p.type FROM tasks p
        WHERE p.team_id = sqlc.arg(team_id) AND p.id = sqlc.narg(parent_id) AND p.trashed_at IS NULL), '')::text AS parent_type,
    EXISTS (SELECT 1 FROM tasks c
        WHERE c.team_id = sqlc.arg(team_id) AND c.parent_id = sqlc.arg(id) AND c.trashed_at IS NULL) AS has_sub_items;
