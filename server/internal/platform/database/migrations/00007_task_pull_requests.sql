-- +goose Up
-- Ticket IDs found in the title, description and branch, such as PLAT-42. The
-- description itself is not stored.
ALTER TABLE github_pull_requests ADD COLUMN ticket_refs text[] NOT NULL DEFAULT '{}';

CREATE TABLE team_repositories (
    team_id uuid NOT NULL REFERENCES teams ON DELETE CASCADE,
    repository_id bigint NOT NULL CHECK (repository_id > 0),
    connected_by uuid REFERENCES users ON DELETE SET NULL,
    connected_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (team_id, repository_id)
);
CREATE INDEX team_repositories_by_repository ON team_repositories (repository_id);

-- An unlinked row stays, so the next webhook does not bring the link back.
CREATE TABLE task_pull_requests (
    team_id uuid NOT NULL,
    task_id uuid NOT NULL,
    repository_id bigint NOT NULL,
    number bigint NOT NULL,
    source text NOT NULL CHECK (source IN ('automatic', 'manual', 'unlinked')),
    changed_by uuid REFERENCES users ON DELETE SET NULL,
    changed_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (team_id, task_id, repository_id, number),
    FOREIGN KEY (team_id, task_id) REFERENCES tasks (team_id, id) ON DELETE CASCADE,
    FOREIGN KEY (team_id, repository_id) REFERENCES team_repositories ON DELETE CASCADE,
    FOREIGN KEY (repository_id, number) REFERENCES github_pull_requests ON DELETE CASCADE
);
CREATE INDEX task_pull_requests_by_pull_request ON task_pull_requests (repository_id, number);

-- Only each reviewer's latest decision counts.
CREATE VIEW pull_request_summaries AS
SELECT p.repository_id, p.number, p.repository, p.title, p.url,
    CASE WHEN p.merged_at IS NOT NULL THEN 'merged' WHEN p.state = 'closed' THEN 'closed'
         WHEN p.draft THEN 'draft' ELSE 'open' END AS state,
    (SELECT CASE WHEN bool_or(latest.state = 'changes_requested') THEN 'changes_requested'
                 WHEN bool_or(latest.state = 'approved') THEN 'approved' ELSE 'none' END
     FROM (SELECT DISTINCT ON (r.reviewer_id) r.state FROM github_reviews r
           WHERE r.repository_id = p.repository_id AND r.number = p.number
           ORDER BY r.reviewer_id, r.submitted_at DESC, r.id DESC) latest) AS review
FROM github_pull_requests p;

-- +goose Down
DROP VIEW pull_request_summaries;
DROP TABLE task_pull_requests;
DROP TABLE team_repositories;
ALTER TABLE github_pull_requests DROP COLUMN ticket_refs;
