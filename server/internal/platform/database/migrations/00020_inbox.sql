-- +goose Up
-- Someone who unsubscribes keeps a row that says so, or their next comment would subscribe
-- them again. Leaving the team removes the rows of both tables.
CREATE TABLE task_subscribers (
    team_id uuid NOT NULL,
    task_id uuid NOT NULL,
    user_id uuid NOT NULL,
    subscribed boolean NOT NULL DEFAULT true,
    PRIMARY KEY (team_id, task_id, user_id),
    FOREIGN KEY (team_id, task_id) REFERENCES tasks (team_id, id) ON DELETE CASCADE,
    FOREIGN KEY (team_id, user_id) REFERENCES team_members (team_id, user_id) ON DELETE CASCADE
);
CREATE INDEX task_subscribers_by_user ON task_subscribers (team_id, user_id);

INSERT INTO task_subscribers (team_id, task_id, user_id)
SELECT DISTINCT t.team_id, t.id, m.user_id
FROM tasks t JOIN team_members m ON m.team_id = t.team_id AND m.user_id IN (t.created_by, t.assignee_id);

CREATE TABLE notifications (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id uuid NOT NULL,
    team_id uuid NOT NULL,
    task_id uuid NOT NULL,
    comment_id uuid,
    kind text NOT NULL CHECK (kind IN ('assigned', 'status', 'comment', 'reply')),
    actor_id uuid REFERENCES users ON DELETE SET NULL,
    assignee_id uuid REFERENCES users ON DELETE SET NULL,
    status_name text,
    created_at timestamptz NOT NULL DEFAULT now(),
    read_at timestamptz,
    FOREIGN KEY (team_id, user_id) REFERENCES team_members (team_id, user_id) ON DELETE CASCADE,
    FOREIGN KEY (team_id, task_id) REFERENCES tasks (team_id, id) ON DELETE CASCADE,
    FOREIGN KEY (team_id, comment_id) REFERENCES comments (team_id, id) ON DELETE CASCADE
);
CREATE INDEX notifications_by_user ON notifications (user_id, id DESC);
CREATE INDEX notifications_by_member ON notifications (team_id, user_id);
CREATE INDEX notifications_by_task ON notifications (team_id, task_id);
CREATE INDEX notifications_by_comment ON notifications (team_id, comment_id) WHERE comment_id IS NOT NULL;

-- +goose Down
DROP TABLE notifications;
DROP TABLE task_subscribers;
