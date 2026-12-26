-- name: ListStatuses :many
SELECT id, name, category FROM statuses WHERE team_id = $1 ORDER BY position, id;

-- name: ListTasks :many
-- A task never shows a parent or blocker that is in the trash. The link is kept, so it is
-- back when that task is restored.
SELECT t.id, t.ticket_number, t.title, t.description, t.description_version, t.status_id, t.rank, t.type,
    t.priority, t.project, t.assignee_id, t.labels, t.due_at, t.due_on, t.estimate,
    (SELECT p.id FROM tasks p WHERE p.team_id = t.team_id AND p.id = t.parent_id AND p.trashed_at IS NULL) AS parent_id,
    t.version, t.created_by, t.created_at, t.updated_at, t.started_at, t.completed_at, t.canceled_at, t.trashed_at,
    ARRAY(SELECT b.blocked_by FROM task_blocks b JOIN tasks o ON o.team_id = b.team_id AND o.id = b.blocked_by
          WHERE b.team_id = t.team_id AND b.task_id = t.id AND o.trashed_at IS NULL ORDER BY b.blocked_by)::uuid[] AS blocked_by
FROM tasks t
WHERE t.team_id = sqlc.arg(team_id) AND t.id = ANY(sqlc.arg(ids)::uuid[]) AND (t.trashed_at IS NOT NULL) = sqlc.arg(trashed)::boolean;

-- name: CreateTask :exec
WITH ticket AS (
    UPDATE teams SET last_number = last_number + 1 WHERE teams.id = sqlc.arg(team_id) RETURNING last_number
), picked AS (
    SELECT s.category FROM statuses s WHERE s.team_id = sqlc.arg(team_id) AND s.id = sqlc.arg(status_id)::text
)
INSERT INTO tasks (team_id, id, ticket_number, title, description, status_id, rank, type, priority,
    project, assignee_id, labels, due_at, due_on, estimate, parent_id, created_by, started_at, completed_at, canceled_at)
SELECT sqlc.arg(team_id), sqlc.arg(id), last_number, sqlc.arg(title), sqlc.arg(description), sqlc.arg(status_id)::text,
    sqlc.arg(rank), sqlc.arg(type), sqlc.arg(priority), sqlc.narg(project), sqlc.narg(assignee_id),
    sqlc.arg(labels)::text[], sqlc.narg(due_at), sqlc.narg(due_on), sqlc.narg(estimate), sqlc.narg(parent_id), sqlc.arg(created_by),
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
    type = sqlc.arg(type), priority = sqlc.arg(priority), project = sqlc.narg(project), assignee_id = sqlc.narg(assignee_id),
    labels = sqlc.arg(labels)::text[], due_at = sqlc.narg(due_at), due_on = sqlc.narg(due_on), estimate = sqlc.narg(estimate),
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

-- name: ListTasksShowing :many
-- Tasks that show this one as their parent or blocker.
SELECT t.id FROM tasks t WHERE t.team_id = sqlc.arg(team_id) AND t.parent_id = sqlc.arg(id)
UNION
SELECT b.task_id FROM task_blocks b WHERE b.team_id = sqlc.arg(team_id) AND b.blocked_by = sqlc.arg(id);

-- name: ClearBlockers :exec
-- A blocker in the trash is not shown, so leaving it out of an edit does not remove it.
DELETE FROM task_blocks b USING tasks o
WHERE b.team_id = sqlc.arg(team_id) AND b.task_id = sqlc.arg(task_id)
  AND o.team_id = b.team_id AND o.id = b.blocked_by AND o.trashed_at IS NULL;

-- name: AddBlockers :execrows
INSERT INTO task_blocks (team_id, task_id, blocked_by)
SELECT t.team_id, sqlc.arg(task_id), t.id FROM tasks t
WHERE t.team_id = sqlc.arg(team_id) AND t.id = ANY(sqlc.arg(blocked_by)::uuid[]) AND t.trashed_at IS NULL;

-- name: HasRelationCycle :one
-- UNION drops repeated rows, so each walk ends even inside a loop.
WITH RECURSIVE parents AS (
    SELECT t.team_id, t.id AS origin, t.parent_id AS linked FROM tasks t
    WHERE t.team_id = sqlc.arg(team_id) AND t.id = sqlc.arg(id)
    UNION
    SELECT t.team_id, p.origin, t.parent_id FROM tasks t JOIN parents p ON t.team_id = p.team_id AND t.id = p.linked
), blockers AS (
    SELECT b.team_id, b.task_id AS origin, b.blocked_by AS linked FROM task_blocks b
    WHERE b.team_id = sqlc.arg(team_id) AND b.task_id = sqlc.arg(id)
    UNION
    SELECT b.team_id, p.origin, b.blocked_by FROM task_blocks b JOIN blockers p ON b.team_id = p.team_id AND b.task_id = p.linked
)
SELECT (EXISTS (SELECT 1 FROM parents WHERE linked = origin)
     OR EXISTS (SELECT 1 FROM blockers WHERE linked = origin))::boolean AS has_cycle;

-- name: ParentRules :one
-- What the subtask rule depends on. The team lock keeps both answers true until commit.
SELECT coalesce((SELECT p.type FROM tasks p
        WHERE p.team_id = sqlc.arg(team_id) AND p.id = sqlc.narg(parent_id) AND p.trashed_at IS NULL), '')::text AS parent_type,
    EXISTS (SELECT 1 FROM tasks c
        WHERE c.team_id = sqlc.arg(team_id) AND c.parent_id = sqlc.arg(id) AND c.trashed_at IS NULL) AS has_sub_items;
