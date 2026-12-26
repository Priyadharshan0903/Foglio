-- name: LockTeam :one
-- Every write takes this lock first, so checks for repeated operations, stale edits
-- and circular links cannot race with another write in the team.
SELECT t.id FROM teams t JOIN team_members m ON m.team_id = t.id
WHERE t.id = sqlc.arg(team_id) AND m.user_id = sqlc.arg(user_id)
FOR NO KEY UPDATE OF t;

-- name: TeamSeq :one
SELECT t.last_seq FROM teams t JOIN team_members m ON m.team_id = t.id
WHERE t.id = sqlc.arg(team_id) AND m.user_id = sqlc.arg(user_id);

-- name: IsTeamMember :one
SELECT EXISTS (SELECT 1 FROM team_members WHERE team_id = $1 AND user_id = $2);

-- name: FindOperation :one
SELECT kind, entity_id FROM changes WHERE team_id = $1 AND op_id = $2;

-- name: WasRecorded :one
SELECT EXISTS (SELECT 1 FROM changes WHERE team_id = $1 AND kind = $2 AND entity_id = $3);

-- name: RecordChange :one
-- The team row stays locked until commit, so numbers become visible in order. With a
-- sequence, a reader could see 8 before 7 commits, and then never fetch 7.
WITH next AS (
    UPDATE teams SET last_seq = last_seq + 1 WHERE id = sqlc.arg(team_id) RETURNING id, last_seq
)
INSERT INTO changes (team_id, seq, kind, entity_id, op_id, actor_id)
SELECT id, last_seq, sqlc.arg(kind)::text, sqlc.arg(entity_id)::uuid, sqlc.narg(op_id)::uuid, sqlc.arg(actor_id)::uuid FROM next
RETURNING seq;

-- name: RecordChanges :many
-- RecordChange for several items of one kind. They have no operation of their own.
WITH items AS (
    SELECT DISTINCT unnest(sqlc.arg(ids)::uuid[]) AS id
), numbered AS (
    SELECT id, row_number() OVER (ORDER BY id) AS place FROM items
), next AS (
    UPDATE teams SET last_seq = last_seq + (SELECT count(*) FROM items) WHERE id = sqlc.arg(team_id) RETURNING id, last_seq
)
INSERT INTO changes (team_id, seq, kind, entity_id, actor_id)
SELECT next.id, next.last_seq - (SELECT count(*) FROM items) + numbered.place, sqlc.arg(kind)::text, numbered.id, sqlc.arg(actor_id)::uuid
FROM next CROSS JOIN numbered
RETURNING entity_id, seq;

-- name: ListChanges :many
-- Only the latest change of each item, because the response carries its current state.
SELECT c.seq, c.kind, c.entity_id FROM changes c
WHERE c.team_id = sqlc.arg(team_id) AND c.seq > sqlc.arg(after)
  AND (cardinality(sqlc.arg(kinds)::text[]) = 0 OR c.kind = ANY(sqlc.arg(kinds)::text[]))
  AND NOT EXISTS (
      SELECT 1 FROM changes later
      WHERE later.team_id = c.team_id AND later.kind = c.kind AND later.entity_id = c.entity_id AND later.seq > c.seq
  )
ORDER BY c.seq LIMIT sqlc.arg(page_size);
