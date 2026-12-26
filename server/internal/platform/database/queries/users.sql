-- name: FindUser :one
SELECT id, name, email FROM users WHERE issuer = $1 AND subject = $2;

-- name: GetUser :one
SELECT id, name, email FROM users WHERE id = $1;

-- name: SaveUser :one
INSERT INTO users (issuer, subject, name, email) VALUES ($1, $2, $3, $4)
ON CONFLICT (issuer, subject) DO UPDATE
SET name = coalesce(excluded.name, users.name), email = coalesce(excluded.email, users.email)
RETURNING id;
