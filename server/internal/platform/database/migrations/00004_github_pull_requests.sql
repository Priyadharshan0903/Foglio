-- +goose Up
CREATE TABLE github_deliveries (
    id uuid PRIMARY KEY,
    event text NOT NULL,
    received_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX github_deliveries_by_age ON github_deliveries (received_at);

-- GitHub's numeric repository ID survives renames and transfers.
CREATE TABLE github_pull_requests (
    repository_id bigint NOT NULL CHECK (repository_id > 0),
    number bigint NOT NULL CHECK (number > 0),
    repository text NOT NULL,
    title text NOT NULL,
    url text NOT NULL,
    head_ref text NOT NULL,
    state text NOT NULL CHECK (state IN ('open', 'closed')),
    draft boolean NOT NULL,
    merged_at timestamptz,
    updated_at timestamptz NOT NULL,
    PRIMARY KEY (repository_id, number),
    CHECK (merged_at IS NULL OR state = 'closed')
);

CREATE TABLE github_reviews (
    id bigint PRIMARY KEY CHECK (id > 0),
    repository_id bigint NOT NULL,
    number bigint NOT NULL,
    reviewer_id bigint NOT NULL,
    state text NOT NULL CHECK (state IN ('approved', 'changes_requested', 'dismissed')),
    submitted_at timestamptz NOT NULL,
    FOREIGN KEY (repository_id, number) REFERENCES github_pull_requests ON DELETE CASCADE
);
CREATE INDEX github_reviews_by_pull_request
    ON github_reviews (repository_id, number, reviewer_id, submitted_at DESC);

-- +goose Down
DROP TABLE github_reviews;
DROP TABLE github_pull_requests;
DROP TABLE github_deliveries;
