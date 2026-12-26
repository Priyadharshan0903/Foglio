-- +goose Up
-- The repositories a GitHub account has shared with the Foglio GitHub App. GitHub is
-- the source, so these rows are replaced whenever Foglio asks it again.
CREATE TABLE github_installations (
    id bigint PRIMARY KEY CHECK (id > 0),
    account text NOT NULL,
    organization boolean NOT NULL,
    suspended boolean NOT NULL,
    checked_at timestamptz NOT NULL
);

CREATE TABLE github_installation_repositories (
    installation_id bigint NOT NULL REFERENCES github_installations ON DELETE CASCADE,
    repository_id bigint NOT NULL CHECK (repository_id > 0),
    name text NOT NULL,
    private boolean NOT NULL,
    PRIMARY KEY (installation_id, repository_id)
);
CREATE INDEX github_installation_repositories_by_repository ON github_installation_repositories (repository_id);

CREATE TABLE org_github_installations (
    org_id uuid NOT NULL REFERENCES organizations ON DELETE CASCADE,
    installation_id bigint NOT NULL REFERENCES github_installations ON DELETE CASCADE,
    connected_by uuid REFERENCES users ON DELETE SET NULL,
    connected_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (org_id, installation_id)
);
CREATE INDEX org_github_installations_by_installation ON org_github_installations (installation_id);

-- One trip through the browser. Only digests of the links' secrets are stored.
CREATE TABLE github_connection_attempts (
    state_hash bytea PRIMARY KEY,
    org_id uuid NOT NULL REFERENCES organizations ON DELETE CASCADE,
    user_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    verifier text NOT NULL,
    installation_id bigint,
    confirm_hash bytea UNIQUE,
    expires_at timestamptz NOT NULL DEFAULT now() + interval '15 minutes'
);

-- +goose Down
DROP TABLE github_connection_attempts;
DROP TABLE org_github_installations;
DROP TABLE github_installation_repositories;
DROP TABLE github_installations;
