-- name: ListNotes :many
SELECT id, title, body, body_version, folder, pin, conflict_of, version, created_by, created_at, updated_at, trashed_at
FROM notes WHERE team_id = sqlc.arg(team_id) AND id = ANY(sqlc.arg(ids)::uuid[]);

-- name: CreateNote :exec
INSERT INTO notes (team_id, id, title, body, folder, pin, conflict_of, created_by, trashed_at)
VALUES (sqlc.arg(team_id), sqlc.arg(id), sqlc.arg(title), sqlc.arg(body), sqlc.arg(folder), sqlc.narg(pin),
    sqlc.narg(conflict_of), sqlc.arg(created_by), CASE WHEN sqlc.arg(trashed)::boolean THEN now() END);

-- name: UpdateNote :exec
UPDATE notes n SET title = sqlc.arg(title), body = sqlc.arg(body), folder = sqlc.arg(folder), pin = sqlc.narg(pin),
    trashed_at = CASE WHEN sqlc.arg(trashed)::boolean THEN coalesce(n.trashed_at, now()) END,
    body_version = CASE WHEN n.body = sqlc.arg(body) THEN n.body_version ELSE n.version + 1 END,
    version = n.version + 1, updated_at = now()
WHERE n.team_id = sqlc.arg(team_id) AND n.id = sqlc.arg(id);

-- name: DeleteNote :exec
DELETE FROM notes WHERE team_id = $1 AND id = $2;
