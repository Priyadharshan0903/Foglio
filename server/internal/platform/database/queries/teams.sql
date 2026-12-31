-- name: CheckSchema :exec
-- Check the serving role's access without reading personal or team records.
SELECT u.name, o.id, om.role, t.ticket_key, tm.team_id, ev.id, gd.id, pr.number, rv.id,
    st.id, tk.id, rl.task_id, ch.seq, nt.id, tr.repository_id, tp.number,
    gi.id, gr.pulls_checked_at, go.org_id, ga.org_id, te.field, lb.id, tl.task_id, pj.id, pt.team_id, cm.id, cy.id,
    ts.subscribed, nf.id
FROM users u, organizations o, org_members om, teams t, team_members tm, team_invites ti, org_member_events ev,
    github_deliveries gd, github_pull_requests pr, github_reviews rv,
    statuses st, tasks tk, task_relations rl, changes ch, notes nt, team_repositories tr, task_pull_requests tp,
    github_installations gi, github_installation_repositories gr, org_github_installations go, github_connection_attempts ga,
    task_events te, labels lb, task_labels tl, projects pj, project_teams pt, comments cm, cycles cy,
    task_subscribers ts, notifications nf
LIMIT 0;

-- name: ListTeamsForUser :many
SELECT t.id, t.name, t.ticket_key, o.id AS org_id, o.name AS org_name, om.role
FROM team_members tm
JOIN teams t ON (t.org_id, t.id) = (tm.org_id, tm.team_id)
JOIN org_members om ON (om.org_id, om.user_id) = (tm.org_id, tm.user_id)
JOIN organizations o ON o.id = tm.org_id
WHERE tm.user_id = $1
ORDER BY o.name, t.name, t.id;

-- name: ListOrganizations :many
SELECT o.id, o.name, m.role
FROM organizations o JOIN org_members m ON o.id = m.org_id
WHERE m.user_id = $1 ORDER BY lower(o.name), o.id;

-- name: CreateOrganization :one
INSERT INTO organizations (name) VALUES ($1) RETURNING id;

-- name: AddOrganizationOwner :exec
WITH added AS (
    INSERT INTO org_members (org_id, user_id, role) VALUES ($1, $2, 'owner')
    RETURNING org_id, user_id, role
)
INSERT INTO org_member_events (org_id, actor_id, user_id, new_role)
SELECT org_id, user_id, user_id, role FROM added;

-- name: JoinOrganization :exec
WITH added AS (
    INSERT INTO org_members (org_id, user_id, role) VALUES ($1, $2, 'member')
    ON CONFLICT (org_id, user_id) DO NOTHING
    RETURNING org_id, user_id, role
)
INSERT INTO org_member_events (org_id, actor_id, user_id, new_role)
SELECT org_id, user_id, user_id, role FROM added;

-- name: LockTicketKeys :exec
-- Teams in one organization are created one at a time, so a chosen key is still free
-- when the team is saved.
SELECT pg_advisory_xact_lock(hashtextextended('ticket-keys:' || sqlc.arg(org_id)::uuid::text, 0));

-- name: FreeTicketKey :one
-- PLAT, then PLAT2, PLAT3 and so on. One more candidate than there are teams always
-- leaves a free one.
SELECT (sqlc.arg(base)::text || CASE WHEN n = 1 THEN '' ELSE n::text END)::text AS ticket_key
FROM generate_series(1, (SELECT count(*) + 1 FROM teams c WHERE c.org_id = sqlc.arg(org_id))) AS n
WHERE NOT EXISTS (
    SELECT 1 FROM teams t WHERE t.org_id = sqlc.arg(org_id)
      AND t.ticket_key = sqlc.arg(base)::text || CASE WHEN n = 1 THEN '' ELSE n::text END
)
ORDER BY n LIMIT 1;

-- name: CreateTeam :one
INSERT INTO teams (org_id, name, ticket_key)
SELECT m.org_id, sqlc.arg(name)::text, sqlc.arg(ticket_key)::text FROM org_members m
WHERE m.org_id = sqlc.arg(org_id) AND m.user_id = sqlc.arg(user_id) AND m.role IN ('owner','admin')
FOR SHARE
RETURNING id;

-- name: JoinTeam :execrows
INSERT INTO team_members (org_id, team_id, user_id) VALUES ($1, $2, $3)
ON CONFLICT (team_id, user_id) DO NOTHING;

-- name: CreateInvite :execrows
INSERT INTO team_invites (token_hash, org_id, team_id, created_by)
SELECT sqlc.arg(token_hash)::bytea, m.org_id, tm.team_id, m.user_id
FROM org_members m JOIN team_members tm USING (org_id, user_id)
WHERE tm.team_id = sqlc.arg(team_id) AND m.user_id = sqlc.arg(user_id) AND m.role IN ('owner','admin')
FOR SHARE;

-- name: RedeemInvite :one
UPDATE team_invites i SET accepted_at = now()
FROM org_members m
WHERE i.token_hash = $1 AND i.accepted_at IS NULL AND i.expires_at > now()
AND m.org_id = i.org_id AND m.user_id = i.created_by AND m.role IN ('owner','admin')
RETURNING i.org_id, i.team_id;

-- name: RenameOrganization :execrows
-- Changes nothing unless the caller is an owner or admin.
UPDATE organizations o SET name = sqlc.arg(name)
WHERE o.id = sqlc.arg(org_id) AND EXISTS (
    SELECT 1 FROM org_members m
    WHERE m.org_id = o.id AND m.user_id = sqlc.arg(user_id) AND m.role IN ('owner', 'admin')
);

-- name: RenameTeam :execrows
-- Changes nothing unless the caller is an owner or admin who is on the team. The ticket key
-- stays, because branch names and pull requests use it.
UPDATE teams t SET name = sqlc.arg(name)
WHERE t.id = sqlc.arg(team_id) AND EXISTS (
    SELECT 1 FROM team_members tm JOIN org_members m ON (m.org_id, m.user_id) = (tm.org_id, tm.user_id)
    WHERE tm.team_id = t.id AND tm.user_id = sqlc.arg(user_id) AND m.role IN ('owner', 'admin')
);

-- name: TeamOrganization :one
SELECT org_id FROM teams WHERE id = $1;
