-- name: AutoSubscribe :exec
-- Someone who unsubscribed stays unsubscribed.
INSERT INTO task_subscribers (team_id, task_id, user_id) VALUES (sqlc.arg(team_id), sqlc.arg(task_id), sqlc.arg(user_id))
ON CONFLICT DO NOTHING;

-- name: Subscribe :exec
INSERT INTO task_subscribers (team_id, task_id, user_id, subscribed)
VALUES (sqlc.arg(team_id), sqlc.arg(task_id), sqlc.arg(user_id), sqlc.arg(subscribed))
ON CONFLICT (team_id, task_id, user_id) DO UPDATE SET subscribed = excluded.subscribed;

-- name: ListSubscribers :many
SELECT user_id FROM task_subscribers WHERE team_id = sqlc.arg(team_id) AND task_id = sqlc.arg(task_id) AND subscribed ORDER BY user_id;

-- name: Notify :exec
-- Tells every subscriber except the person who made the change.
INSERT INTO notifications (user_id, team_id, task_id, comment_id, kind, actor_id, assignee_id, status_name)
SELECT s.user_id, s.team_id, s.task_id, sqlc.narg(comment_id), sqlc.arg(kind), sqlc.arg(actor_id), sqlc.narg(assignee_id),
    (SELECT st.name FROM statuses st WHERE st.team_id = s.team_id AND st.id = sqlc.narg(status_id)::text)
FROM task_subscribers s
WHERE s.team_id = sqlc.arg(team_id) AND s.task_id = sqlc.arg(task_id) AND s.subscribed AND s.user_id <> sqlc.arg(actor_id);

-- name: RemoveOldNotifications :exec
-- Runs for the people who are being notified, so nobody's inbox grows forever.
DELETE FROM notifications n USING task_subscribers s
WHERE s.team_id = sqlc.arg(team_id) AND s.task_id = sqlc.arg(task_id) AND n.user_id = s.user_id AND n.read_at < now() - interval '90 days';

-- name: ListNotifications :many
-- Leaves out a task in the trash, and a comment whose text was deleted.
SELECT n.id, n.kind, n.team_id, n.task_id, tm.ticket_key, t.ticket_number, t.title, n.comment_id, coalesce(left(c.body, 200), '')::text AS comment_text,
    n.actor_id, u.name AS actor_name, n.assignee_id, n.status_name, n.created_at, n.read_at
FROM notifications n
JOIN teams tm ON tm.id = n.team_id
JOIN tasks t ON t.team_id = n.team_id AND t.id = n.task_id
LEFT JOIN comments c ON c.team_id = n.team_id AND c.id = n.comment_id
LEFT JOIN users u ON u.id = n.actor_id
WHERE n.user_id = sqlc.arg(user_id) AND n.id < sqlc.arg(before) AND t.trashed_at IS NULL AND c.deleted_at IS NULL
ORDER BY n.id DESC LIMIT sqlc.arg(page_size);

-- name: CountUnread :one
SELECT count(*) FROM notifications n
JOIN tasks t ON t.team_id = n.team_id AND t.id = n.task_id
LEFT JOIN comments c ON c.team_id = n.team_id AND c.id = n.comment_id
WHERE n.user_id = sqlc.arg(user_id) AND n.read_at IS NULL AND t.trashed_at IS NULL AND c.deleted_at IS NULL;

-- name: MarkNotification :execrows
UPDATE notifications SET read_at = CASE WHEN sqlc.arg(read)::boolean THEN coalesce(read_at, now()) END
WHERE id = sqlc.arg(id) AND user_id = sqlc.arg(user_id);

-- name: MarkNotificationsRead :exec
UPDATE notifications SET read_at = now() WHERE user_id = sqlc.arg(user_id) AND id <= sqlc.arg(up_to) AND read_at IS NULL;
