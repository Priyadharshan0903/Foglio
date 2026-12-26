-- name: ListLabels :many
SELECT id, name, color FROM labels WHERE team_id = sqlc.arg(team_id) ORDER BY lower(name), id;

-- name: GetLabels :many
SELECT id, name, color FROM labels WHERE team_id = sqlc.arg(team_id) AND id = ANY(sqlc.arg(ids)::uuid[]);

-- name: AddLabel :exec
INSERT INTO labels (team_id, id, name, color) VALUES (sqlc.arg(team_id), sqlc.arg(id), sqlc.arg(name), sqlc.narg(color));

-- name: UpdateLabel :exec
UPDATE labels SET name = sqlc.arg(name), color = sqlc.narg(color) WHERE team_id = sqlc.arg(team_id) AND id = sqlc.arg(id);

-- name: DeleteLabel :exec
DELETE FROM labels WHERE team_id = sqlc.arg(team_id) AND id = sqlc.arg(id);

-- name: ListLabeledTasks :many
SELECT task_id FROM task_labels WHERE team_id = sqlc.arg(team_id) AND label_id = sqlc.arg(label_id);

-- name: AddMissingLabels :many
-- A name that differs only in case is the label that already exists.
INSERT INTO labels (team_id, name)
SELECT sqlc.arg(team_id), unnest(sqlc.arg(names)::text[])
ON CONFLICT DO NOTHING
RETURNING id;

-- name: ClearTaskLabels :exec
DELETE FROM task_labels WHERE team_id = sqlc.arg(team_id) AND task_id = sqlc.arg(task_id);

-- name: SetTaskLabels :exec
INSERT INTO task_labels (team_id, task_id, label_id, position)
SELECT l.team_id, sqlc.arg(task_id), l.id, min(place)
FROM generate_subscripts(sqlc.arg(names)::text[], 1) AS place
JOIN labels l ON l.team_id = sqlc.arg(team_id) AND lower(l.name) = lower((sqlc.arg(names)::text[])[place])
GROUP BY l.team_id, l.id;
