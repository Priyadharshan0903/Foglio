-- name: LockRepository :exec
-- Taken before any team lock. Saving a delivery, connecting a repository and linking by
-- URL then run one at a time, so none of them misses what another just saved.
SELECT pg_advisory_xact_lock(hashtextextended('github-repository', sqlc.arg(repository_id)::bigint));

-- name: GetPullRequest :one
SELECT repository, title, url, state::text AS state, review::text AS review
FROM pull_request_summaries WHERE repository_id = $1 AND number = $2;

-- name: FindPullRequest :one
SELECT p.repository_id, p.number FROM github_pull_requests p
JOIN team_repositories tr ON tr.repository_id = p.repository_id
WHERE tr.team_id = sqlc.arg(team_id) AND lower(p.repository) = lower(sqlc.arg(repository)::text) AND p.number = sqlc.arg(number)
ORDER BY p.updated_at DESC LIMIT 1;

-- name: ListTaskPullRequests :many
SELECT l.task_id, l.repository_id, l.number, (l.source = 'manual')::boolean AS manual,
    s.repository, s.title, s.url, s.state::text AS state, s.review::text AS review
FROM task_pull_requests l
JOIN pull_request_summaries s ON s.repository_id = l.repository_id AND s.number = l.number
WHERE l.team_id = sqlc.arg(team_id) AND l.task_id = ANY(sqlc.arg(ids)::uuid[]) AND l.source <> 'unlinked'
ORDER BY s.repository, l.number;

-- name: IsTeamManager :one
SELECT EXISTS (
    SELECT 1 FROM team_members tm JOIN org_members m ON m.org_id = tm.org_id AND m.user_id = tm.user_id
    WHERE tm.team_id = $1 AND tm.user_id = $2 AND m.role IN ('owner', 'admin')
);

-- name: ListTeamRepositories :many
SELECT tr.repository_id, coalesce(
    (SELECT r.name FROM github_installation_repositories r WHERE r.repository_id = tr.repository_id LIMIT 1),
    (SELECT p.repository FROM github_pull_requests p WHERE p.repository_id = tr.repository_id ORDER BY p.updated_at DESC LIMIT 1),
    '')::text AS repository
FROM team_repositories tr WHERE tr.team_id = $1 ORDER BY 2;

-- name: ConnectRepository :execrows
INSERT INTO team_repositories (team_id, repository_id, connected_by) VALUES ($1, $2, $3) ON CONFLICT DO NOTHING;

-- name: DisconnectRepository :exec
DELETE FROM team_repositories WHERE team_id = $1 AND repository_id = $2;

-- name: LockConnectedTeams :many
SELECT t.id FROM teams t JOIN team_repositories tr ON tr.team_id = t.id
WHERE tr.repository_id = $1 ORDER BY t.id FOR NO KEY UPDATE OF t;

-- name: ListLinkedTasks :many
SELECT DISTINCT task_id FROM task_pull_requests
WHERE team_id = sqlc.arg(team_id) AND repository_id = sqlc.arg(repository_id) AND source <> 'unlinked'
  AND (sqlc.narg(number)::bigint IS NULL OR number = sqlc.narg(number));

-- name: AddAutomaticLinks :many
-- Existing rows win, which keeps manual links and explicit unlinks as they are. Joining on
-- the ticket number uses its index, so connecting a busy repository stays fast.
INSERT INTO task_pull_requests (team_id, task_id, repository_id, number, source)
SELECT k.team_id, k.id, p.repository_id, p.number, 'automatic'
FROM teams t
JOIN team_repositories tr ON tr.team_id = t.id
JOIN github_pull_requests p ON p.repository_id = tr.repository_id
CROSS JOIN LATERAL unnest(p.ticket_refs) AS ref
JOIN tasks k ON k.team_id = t.id AND k.ticket_number = split_part(ref, '-', 2)::bigint
WHERE t.id = sqlc.arg(team_id) AND p.repository_id = sqlc.arg(repository_id)
  AND (sqlc.narg(number)::bigint IS NULL OR p.number = sqlc.narg(number))
  AND split_part(ref, '-', 1) = t.ticket_key
ON CONFLICT DO NOTHING
RETURNING task_id;

-- name: LinkNewTask :exec
-- For pull requests that named the ticket before the task existed.
INSERT INTO task_pull_requests (team_id, task_id, repository_id, number, source)
SELECT k.team_id, k.id, p.repository_id, p.number, 'automatic'
FROM tasks k
JOIN teams t ON t.id = k.team_id
JOIN team_repositories tr ON tr.team_id = t.id
JOIN github_pull_requests p ON p.repository_id = tr.repository_id
WHERE k.team_id = sqlc.arg(team_id) AND k.id = sqlc.arg(task_id)
  AND t.ticket_key || '-' || k.ticket_number = ANY(p.ticket_refs)
ON CONFLICT DO NOTHING;

-- name: RemoveStaleLinks :many
DELETE FROM task_pull_requests l USING tasks k, teams t, github_pull_requests p
WHERE l.team_id = sqlc.arg(team_id) AND l.repository_id = sqlc.arg(repository_id) AND l.number = sqlc.arg(number)
  AND l.source = 'automatic' AND k.team_id = l.team_id AND k.id = l.task_id AND t.id = l.team_id
  AND p.repository_id = l.repository_id AND p.number = l.number
  AND NOT t.ticket_key || '-' || k.ticket_number = ANY(p.ticket_refs)
RETURNING l.task_id;

-- name: LinkPullRequest :exec
INSERT INTO task_pull_requests (team_id, task_id, repository_id, number, source, changed_by)
VALUES ($1, $2, $3, $4, 'manual', $5)
ON CONFLICT (team_id, task_id, repository_id, number) DO UPDATE
SET source = 'manual', changed_by = excluded.changed_by, changed_at = now();

-- name: UnlinkPullRequest :execrows
UPDATE task_pull_requests SET source = 'unlinked', changed_by = sqlc.arg(actor_id), changed_at = now()
WHERE team_id = sqlc.arg(team_id) AND task_id = sqlc.arg(task_id) AND repository_id = sqlc.arg(repository_id)
  AND number = sqlc.arg(number) AND source <> 'unlinked';
