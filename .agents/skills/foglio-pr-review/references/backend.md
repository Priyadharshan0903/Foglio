# What to check in the Go server

[server/CONTRIBUTING.md](../../../../server/CONTRIBUTING.md) is the standard. Report a
broken rule as a finding, and say which one. While code is still moving into modules,
do not count the old layout against a PR that did not add to it.

Use the same categories. `swift` stands for correctness and Go here.

- **Access (blocker if wrong):** each endpoint finds the caller, then checks their
  membership in that organization or team in the query itself. An id from the URL
  is never trusted. There is a test in which an outsider tries it.
- **Transactions:** a change and its history row commit together. Rows are locked
  in a fixed order. No network call happens while a lock is held.
- **SQL:** queries live in `queries/*.sql`, and the generated `db/` code matches
  them (`sqlc vet`, `sqlc generate`, no diff). Values are parameters. Lists are
  bounded.
- **Migrations:** a merged file is never edited; a new one is added. The `Down`
  part restores what was there. A new `NOT NULL` column copes with existing rows.
  Consider the old server running against the new tables during a release.
- **Errors:** wrapped with `%w`, compared with `errors.Is`. Database details do not
  reach the client or the logs if they could contain user content.
- **HTTP:** request bodies have a size limit and reject unknown fields, and
  handlers pass `r.Context()` down. `contracts/openapi.yaml` matches.
- **Tests** run against a real PostgreSQL with `-race`, and cover the refused case
  as well as the allowed one.
