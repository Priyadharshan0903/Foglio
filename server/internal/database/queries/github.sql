-- name: RecordGitHubDelivery :execrows
-- Returns 0 for a repeated delivery. Also clears a few old rows. GitHub only
-- redelivers recent events, so IDs older than 30 days are no longer needed.
WITH expired AS (
    DELETE FROM github_deliveries WHERE id IN (
        SELECT id FROM github_deliveries WHERE received_at < now() - interval '30 days'
        ORDER BY received_at LIMIT 100 FOR UPDATE SKIP LOCKED
    )
)
INSERT INTO github_deliveries (id, event) VALUES ($1, $2)
ON CONFLICT (id) DO NOTHING;

-- name: SavePullRequest :exec
-- Deliveries can arrive out of order, so an older snapshot never replaces a newer
-- one. GitHub timestamps have one-second precision. On a tie, closed wins over open.
INSERT INTO github_pull_requests AS p
    (repository_id, number, repository, title, url, head_ref, state, draft, merged_at, updated_at, ticket_refs)
VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11)
ON CONFLICT (repository_id, number) DO UPDATE SET
    repository = excluded.repository, title = excluded.title, url = excluded.url,
    head_ref = excluded.head_ref, state = excluded.state, draft = excluded.draft,
    merged_at = excluded.merged_at, updated_at = excluded.updated_at, ticket_refs = excluded.ticket_refs
WHERE (excluded.updated_at, excluded.state = 'closed') >= (p.updated_at, p.state = 'closed');

-- name: SaveReview :exec
-- A dismissed review stays dismissed, even if its original submission arrives later.
INSERT INTO github_reviews (id, repository_id, number, reviewer_id, state, submitted_at)
VALUES ($1, $2, $3, $4, $5, $6)
ON CONFLICT (id) DO UPDATE SET state = excluded.state
WHERE excluded.state = 'dismissed';
