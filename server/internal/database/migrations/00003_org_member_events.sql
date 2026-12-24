-- +goose Up
CREATE TABLE org_member_events (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    org_id uuid NOT NULL REFERENCES organizations ON DELETE CASCADE,
    actor_id uuid REFERENCES users ON DELETE SET NULL,
    user_id uuid REFERENCES users ON DELETE SET NULL,
    previous_role text CHECK (previous_role IN ('owner', 'admin', 'member')),
    new_role text CHECK (new_role IN ('owner', 'admin', 'member')),
    occurred_at timestamptz NOT NULL DEFAULT now(),
    CHECK (previous_role IS DISTINCT FROM new_role)
);
CREATE INDEX org_member_events_by_org ON org_member_events (org_id, id DESC);

-- +goose Down
DROP TABLE org_member_events;
