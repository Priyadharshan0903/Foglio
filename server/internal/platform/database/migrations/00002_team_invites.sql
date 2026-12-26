-- +goose Up
CREATE TABLE team_invites (
    token_hash bytea PRIMARY KEY CHECK (octet_length(token_hash) = 32),
    org_id uuid NOT NULL,
    team_id uuid NOT NULL,
    created_by uuid NOT NULL,
    expires_at timestamptz NOT NULL DEFAULT (now() + interval '7 days'),
    accepted_at timestamptz,
    FOREIGN KEY (org_id, team_id) REFERENCES teams (org_id, id) ON DELETE CASCADE,
    FOREIGN KEY (team_id, created_by) REFERENCES team_members (team_id, user_id) ON DELETE CASCADE
);

-- +goose Down
DROP TABLE team_invites;
