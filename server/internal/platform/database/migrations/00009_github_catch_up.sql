-- +goose Up
-- When Foglio last asked GitHub for a repository's pull requests, and when that last
-- worked. A failure moves only the first, so the next try still covers the gap.
ALTER TABLE github_installation_repositories
    ADD COLUMN pulls_tried_at timestamptz,
    ADD COLUMN pulls_checked_at timestamptz;

-- +goose Down
ALTER TABLE github_installation_repositories
    DROP COLUMN pulls_tried_at,
    DROP COLUMN pulls_checked_at;
