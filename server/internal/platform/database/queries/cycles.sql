-- name: ListCycles :many
SELECT id, number, name, starts_on, ends_on FROM cycles WHERE team_id = sqlc.arg(team_id) ORDER BY starts_on;

-- name: GetCycles :many
SELECT id, number, name, starts_on, ends_on FROM cycles WHERE team_id = sqlc.arg(team_id) AND id = ANY(sqlc.arg(ids)::uuid[]);

-- name: HasOverlappingCycle :one
-- The team lock keeps the answer true until commit.
SELECT EXISTS (
    SELECT 1 FROM cycles
    WHERE team_id = sqlc.arg(team_id) AND id <> sqlc.arg(id) AND starts_on <= sqlc.arg(ends_on) AND ends_on >= sqlc.arg(starts_on)
);

-- name: AddCycle :exec
INSERT INTO cycles (team_id, id, number, name, starts_on, ends_on)
SELECT sqlc.arg(team_id), sqlc.arg(id), coalesce(max(c.number), 0) + 1, sqlc.narg(name), sqlc.arg(starts_on), sqlc.arg(ends_on)
FROM cycles c WHERE c.team_id = sqlc.arg(team_id);

-- name: UpdateCycle :exec
UPDATE cycles SET name = sqlc.narg(name), starts_on = sqlc.arg(starts_on), ends_on = sqlc.arg(ends_on)
WHERE team_id = sqlc.arg(team_id) AND id = sqlc.arg(id);

-- name: DeleteCycle :exec
DELETE FROM cycles WHERE team_id = sqlc.arg(team_id) AND id = sqlc.arg(id);

-- name: ListCycleTasks :many
SELECT id FROM tasks WHERE team_id = sqlc.arg(team_id) AND cycle_id = sqlc.arg(cycle_id);
