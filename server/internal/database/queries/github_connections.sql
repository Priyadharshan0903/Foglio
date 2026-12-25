-- name: OrgRole :one
SELECT role FROM org_members WHERE org_id = $1 AND user_id = $2;

-- name: LockOrgOwner :one
-- Keeps the caller an owner until the transaction ends.
SELECT user_id FROM org_members WHERE org_id = $1 AND user_id = $2 AND role = 'owner' FOR SHARE;

-- name: StartGitHubConnection :exec
WITH expired AS (DELETE FROM github_connection_attempts WHERE expires_at < now())
INSERT INTO github_connection_attempts (state_hash, org_id, user_id, verifier) VALUES ($1, $2, $3, $4);

-- name: SetConnectionInstallation :one
UPDATE github_connection_attempts SET installation_id = $2
WHERE state_hash = $1 AND confirm_hash IS NULL AND expires_at > now() RETURNING verifier;

-- name: FindConnection :one
-- The installation is 0 until the person has chosen one.
SELECT org_id, verifier, coalesce(installation_id, 0)::bigint AS installation_id FROM github_connection_attempts
WHERE state_hash = $1 AND confirm_hash IS NULL AND expires_at > now();

-- name: AwaitConfirmation :one
-- Matches the installation that was checked, in case the first step was opened again.
UPDATE github_connection_attempts a SET confirm_hash = sqlc.arg(confirm_hash)
FROM organizations o
WHERE a.state_hash = sqlc.arg(state_hash) AND a.installation_id = sqlc.arg(installation_id)::bigint
  AND a.confirm_hash IS NULL AND a.expires_at > now() AND o.id = a.org_id
RETURNING o.name;

-- name: FindConfirmation :one
SELECT installation_id::bigint AS installation_id FROM github_connection_attempts
WHERE confirm_hash = $1 AND expires_at > now();

-- name: UseConfirmation :one
DELETE FROM github_connection_attempts WHERE confirm_hash = $1 AND expires_at > now()
RETURNING org_id, user_id;

-- name: SaveInstallation :execrows
-- Returns 0 when a newer answer from GitHub is already saved. The row stays locked, so
-- changes to one installation run one at a time.
INSERT INTO github_installations AS i (id, account, organization, suspended, checked_at) VALUES ($1, $2, $3, $4, $5)
ON CONFLICT (id) DO UPDATE SET account = excluded.account, organization = excluded.organization,
    suspended = excluded.suspended, checked_at = excluded.checked_at
WHERE i.checked_at <= excluded.checked_at;

-- name: LockInstallation :one
SELECT checked_at FROM github_installations WHERE id = $1 FOR UPDATE;

-- name: HasInstallation :one
SELECT EXISTS (SELECT 1 FROM github_installations WHERE id = $1);

-- name: DeleteInstallation :exec
DELETE FROM github_installations WHERE id = $1;

-- name: DeleteUnusedInstallation :exec
DELETE FROM github_installations i WHERE i.id = $1
  AND NOT EXISTS (SELECT 1 FROM org_github_installations o WHERE o.installation_id = i.id);

-- name: RemoveInstallationRepositories :many
DELETE FROM github_installation_repositories
WHERE installation_id = sqlc.arg(installation_id) AND NOT repository_id = ANY(sqlc.arg(keep)::bigint[])
RETURNING repository_id;

-- name: SaveInstallationRepositories :exec
INSERT INTO github_installation_repositories (installation_id, repository_id, name, private)
SELECT sqlc.arg(installation_id), unnest(sqlc.arg(ids)::bigint[]), unnest(sqlc.arg(names)::text[]), unnest(sqlc.arg(private)::boolean[])
ON CONFLICT (installation_id, repository_id) DO UPDATE SET name = excluded.name, private = excluded.private;

-- name: ConnectInstallation :exec
INSERT INTO org_github_installations (org_id, installation_id, connected_by) VALUES ($1, $2, $3) ON CONFLICT DO NOTHING;

-- name: DisconnectInstallation :execrows
DELETE FROM org_github_installations WHERE org_id = $1 AND installation_id = $2;

-- name: ListInstallations :many
SELECT i.id, i.account, i.organization, i.suspended
FROM org_github_installations o JOIN github_installations i ON i.id = o.installation_id
WHERE o.org_id = $1 ORDER BY lower(i.account), i.id;

-- name: ListInstallationRepositories :many
SELECT r.installation_id, r.repository_id, r.name, r.private
FROM org_github_installations o JOIN github_installation_repositories r ON r.installation_id = o.installation_id
WHERE o.org_id = $1 ORDER BY lower(r.name), r.repository_id;

-- name: LockSharedRepository :one
-- Taken before the repository lock. Removing access waits for this, then sees the new
-- team connection and removes that too.
SELECT r.installation_id, r.name, t.ticket_key FROM github_installation_repositories r
JOIN org_github_installations o ON o.installation_id = r.installation_id
JOIN teams t ON t.org_id = o.org_id
WHERE t.id = sqlc.arg(team_id) AND r.repository_id = sqlc.arg(repository_id)
FOR SHARE OF r, o;

-- name: ListConnections :many
-- An empty organization means every organization.
SELECT tr.team_id, tr.repository_id FROM team_repositories tr JOIN teams t ON t.id = tr.team_id
WHERE tr.repository_id = ANY(sqlc.arg(repositories)::bigint[])
  AND (sqlc.narg(org_id)::uuid IS NULL OR t.org_id = sqlc.narg(org_id))
ORDER BY tr.repository_id, tr.team_id;

-- name: LockTeams :many
SELECT id FROM teams WHERE id = ANY(sqlc.arg(ids)::uuid[]) ORDER BY id FOR NO KEY UPDATE;

-- name: ClaimRepositoryToCheck :one
-- Marks it as tried, so another server or a failing repository cannot hold up the rest.
UPDATE github_installation_repositories r SET pulls_tried_at = now()
FROM (
    SELECT c.installation_id, c.repository_id
    FROM github_installation_repositories c JOIN github_installations i ON i.id = c.installation_id
    WHERE NOT i.suspended AND (c.pulls_tried_at IS NULL OR c.pulls_tried_at < now() - interval '2 minutes')
      AND EXISTS (SELECT 1 FROM team_repositories tr WHERE tr.repository_id = c.repository_id)
    ORDER BY c.pulls_tried_at NULLS FIRST LIMIT 1 FOR UPDATE OF c SKIP LOCKED
) due
WHERE r.installation_id = due.installation_id AND r.repository_id = due.repository_id
RETURNING r.installation_id, r.repository_id, r.name, r.pulls_checked_at, ARRAY(
    SELECT t.ticket_key FROM team_repositories tr JOIN teams t ON t.id = tr.team_id WHERE tr.repository_id = r.repository_id
)::text[] AS ticket_keys, ARRAY(
    SELECT DISTINCT l.number FROM task_pull_requests l WHERE l.repository_id = r.repository_id AND l.source = 'manual'
)::bigint[] AS manual_numbers;

-- name: FinishRepositoryCheck :exec
-- Does nothing if a team connected the repository meanwhile, which asks for a full check.
UPDATE github_installation_repositories SET pulls_checked_at = sqlc.arg(checked_at)
WHERE installation_id = sqlc.arg(installation_id) AND repository_id = sqlc.arg(repository_id)
  AND pulls_checked_at IS NOT DISTINCT FROM sqlc.narg(previous);

-- name: CheckRepositoryFully :exec
-- Run this after connecting commits. Connecting shares a lock on this row, so two people
-- updating it inside that transaction would wait for each other forever.
UPDATE github_installation_repositories SET pulls_checked_at = NULL WHERE repository_id = $1;
