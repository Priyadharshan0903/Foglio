-- name: RemoveRelations :exec
-- Removes the relation of each pair, whichever task it is stored on.
DELETE FROM task_relations
WHERE team_id = sqlc.arg(team_id)
  AND ((task_id = sqlc.arg(task_id) AND related_id = ANY(sqlc.arg(ids)::uuid[]))
    OR (related_id = sqlc.arg(task_id) AND task_id = ANY(sqlc.arg(ids)::uuid[])));

-- name: AddRelations :execrows
INSERT INTO task_relations (team_id, task_id, related_id, kind)
SELECT t.team_id, sqlc.arg(task_id), t.id, sqlc.arg(kind) FROM tasks t
WHERE t.team_id = sqlc.arg(team_id) AND t.id = ANY(sqlc.arg(ids)::uuid[]) AND t.trashed_at IS NULL;

-- name: ListTasksShowing :many
-- Tasks that show this one as their parent or in one of their relations.
SELECT t.id FROM tasks t WHERE t.team_id = sqlc.arg(team_id) AND t.parent_id = sqlc.arg(id)
UNION
SELECT r.task_id FROM task_relations r WHERE r.team_id = sqlc.arg(team_id) AND r.related_id = sqlc.arg(id);

-- name: HasRelationCycle :one
-- UNION drops repeated rows, so each walk ends even inside a loop.
WITH RECURSIVE parents AS (
    SELECT t.team_id, t.id AS origin, t.parent_id AS linked FROM tasks t
    WHERE t.team_id = sqlc.arg(team_id) AND t.id = sqlc.arg(id)
    UNION
    SELECT t.team_id, p.origin, t.parent_id FROM tasks t JOIN parents p ON t.team_id = p.team_id AND t.id = p.linked
), blockers AS (
    SELECT r.team_id, r.task_id AS origin, r.related_id AS linked FROM task_relations r
    WHERE r.team_id = sqlc.arg(team_id) AND r.task_id = sqlc.arg(id) AND r.kind = 'blocked_by'
    UNION
    SELECT r.team_id, b.origin, r.related_id FROM task_relations r
    JOIN blockers b ON r.team_id = b.team_id AND r.task_id = b.linked AND r.kind = 'blocked_by'
)
SELECT (EXISTS (SELECT 1 FROM parents WHERE linked = origin)
     OR EXISTS (SELECT 1 FROM blockers WHERE linked = origin))::boolean AS has_cycle;
