-- name: GetComments :many
-- A comment on a task in the trash is hidden with the task.
SELECT c.id, c.task_id, c.parent_id, c.author_id, c.body, c.created_at, c.edited_at, c.resolved_at, c.deleted_at
FROM comments c JOIN tasks t ON t.team_id = c.team_id AND t.id = c.task_id
WHERE c.team_id = sqlc.arg(team_id) AND c.id = ANY(sqlc.arg(ids)::uuid[]) AND t.trashed_at IS NULL;

-- name: ListTaskComments :many
-- One page, oldest first, that starts after the given comment.
SELECT c.id FROM comments c
WHERE c.team_id = sqlc.arg(team_id) AND c.task_id = sqlc.arg(task_id)
  AND (sqlc.narg(after)::uuid IS NULL OR (c.created_at, c.id) >
    (SELECT a.created_at, a.id FROM comments a WHERE a.team_id = sqlc.arg(team_id) AND a.id = sqlc.narg(after)))
ORDER BY c.created_at, c.id LIMIT sqlc.arg(page_size);

-- name: IsOpenTask :one
SELECT EXISTS (SELECT 1 FROM tasks WHERE team_id = sqlc.arg(team_id) AND id = sqlc.arg(id) AND trashed_at IS NULL);

-- name: AddComment :exec
-- clock_timestamp keeps the order of comments whose transactions waited for the same lock.
INSERT INTO comments (team_id, id, task_id, parent_id, author_id, body, created_at)
VALUES (sqlc.arg(team_id), sqlc.arg(id), sqlc.arg(task_id), sqlc.narg(parent_id), sqlc.arg(author_id), sqlc.arg(body), clock_timestamp());

-- name: UpdateComment :exec
UPDATE comments c SET body = sqlc.arg(body), edited_at = CASE WHEN c.body = sqlc.arg(body) THEN c.edited_at ELSE now() END,
    resolved_at = CASE WHEN sqlc.arg(resolved)::boolean THEN coalesce(c.resolved_at, now()) END
WHERE c.team_id = sqlc.arg(team_id) AND c.id = sqlc.arg(id);

-- name: HasReplies :one
SELECT EXISTS (SELECT 1 FROM comments WHERE team_id = sqlc.arg(team_id) AND task_id = sqlc.arg(task_id) AND parent_id = sqlc.arg(id));

-- name: ClearComment :exec
UPDATE comments SET body = '', edited_at = NULL, deleted_at = now() WHERE team_id = sqlc.arg(team_id) AND id = sqlc.arg(id);

-- name: DeleteComment :exec
DELETE FROM comments WHERE team_id = sqlc.arg(team_id) AND id = sqlc.arg(id);
