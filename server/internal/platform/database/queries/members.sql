-- name: ListOrgMembers :many
SELECT m.user_id, m.role, m.joined_at, (m.user_id = viewer.user_id)::boolean AS is_current_user, u.name, u.email
FROM org_members viewer
JOIN org_members m ON m.org_id = viewer.org_id
JOIN users u ON u.id = m.user_id
WHERE viewer.org_id = sqlc.arg(org_id) AND viewer.user_id = sqlc.arg(actor_id)
ORDER BY m.joined_at, m.user_id;

-- name: ListTeamMembers :many
SELECT m.user_id, m.role, tm.joined_at, (m.user_id = viewer.user_id)::boolean AS is_current_user, u.name, u.email
FROM team_members viewer
JOIN team_members tm ON tm.team_id = viewer.team_id
JOIN org_members m ON (m.org_id, m.user_id) = (tm.org_id, tm.user_id)
JOIN users u ON u.id = m.user_id
WHERE viewer.team_id = sqlc.arg(team_id) AND viewer.user_id = sqlc.arg(user_id)
ORDER BY tm.joined_at, m.user_id;

-- name: LockOrgMembers :many
SELECT m.user_id, m.role
FROM org_members m
WHERE m.org_id = sqlc.arg(org_id)
  AND m.user_id IN (sqlc.arg(actor_id), sqlc.arg(target_id))
  AND EXISTS (
      SELECT 1 FROM org_members a
      WHERE a.org_id = m.org_id AND a.user_id = sqlc.arg(actor_id) AND a.role IN ('owner', 'admin')
  )
ORDER BY m.user_id
FOR UPDATE OF m;

-- name: ChangeOrgRole :execrows
WITH changed AS (
    UPDATE org_members AS m SET role = sqlc.arg(new_role)
    WHERE m.org_id = sqlc.arg(org_id) AND m.user_id = sqlc.arg(target_id)
      AND m.role = sqlc.arg(previous_role) AND m.role <> 'owner'
    RETURNING m.org_id, m.user_id, m.role
)
INSERT INTO org_member_events (org_id, actor_id, user_id, previous_role, new_role)
SELECT org_id, sqlc.arg(actor_id)::uuid, user_id, sqlc.arg(previous_role)::text, role
FROM changed;

-- name: RemoveOrgMember :execrows
WITH removed AS (
    DELETE FROM org_members AS m
    WHERE m.org_id = sqlc.arg(org_id) AND m.user_id = sqlc.arg(target_id) AND m.role <> 'owner'
    RETURNING m.org_id, m.user_id, m.role
)
INSERT INTO org_member_events (org_id, actor_id, user_id, previous_role)
SELECT org_id, sqlc.arg(actor_id)::uuid, user_id, role FROM removed;

-- name: StepDownAsOwner :execrows
-- The first half of handing over an organization. Changes nothing unless the caller is its
-- owner, and their row is already locked.
WITH changed AS (
    UPDATE org_members AS m SET role = 'admin'
    WHERE m.org_id = sqlc.arg(org_id) AND m.user_id = sqlc.arg(user_id) AND m.role = 'owner'
    RETURNING m.org_id, m.user_id
)
INSERT INTO org_member_events (org_id, actor_id, user_id, previous_role, new_role)
SELECT org_id, user_id, user_id, 'owner', 'admin' FROM changed;

-- name: RemoveTeamMember :execrows
-- Nobody can open a team that has no members, not even the owner, so its last one stays.
-- The caller holds the team's lock.
DELETE FROM team_members tm
WHERE tm.team_id = sqlc.arg(team_id) AND tm.user_id = sqlc.arg(user_id)
  AND EXISTS (SELECT 1 FROM team_members o WHERE o.team_id = tm.team_id AND o.user_id <> tm.user_id);
