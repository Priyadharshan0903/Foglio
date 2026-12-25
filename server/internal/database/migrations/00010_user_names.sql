-- +goose Up
-- From the sign-in provider, for display only. A device has neither a name nor an email.
ALTER TABLE users ADD COLUMN name text;

-- +goose Down
ALTER TABLE users DROP COLUMN name;
