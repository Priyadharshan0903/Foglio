# Foglio team API

Start with the [contributor setup guide](../docs/local-development.md). The [HTTP contract](../contracts/openapi.yaml) covers readiness and development-only organization, team and invite routes. Membership is stored in PostgreSQL. Notes, tasks and agent connections remain on the Mac.

## Local development

On macOS, `make dev` at the repository root starts the backend and opens the isolated Foglio Dev app. `make dev-backend` starts only the services. Both commands use [compose.dev.yaml](../compose.dev.yaml) with Docker Desktop and Go 1.26+. Go builds a static Linux binary on the host, so Docker needs only that binary and the official PostgreSQL image from Amazon ECR. `make dev-stop` stops this stack without deleting its database. The two Compose configurations share the same local volume and port.

To reproduce the health-only CI configuration, run the following with Docker Compose v2 or later from the repository root. Use `make dev-backend` for the Mac membership workflow.

```sh
docker compose up --build
```

Compose starts PostgreSQL 17 on a private network, runs the embedded Goose migrations to completion, then starts the API on loopback. In another terminal, run `curl -i http://127.0.0.1:8788/healthz`. Expect HTTP 200 and `{"status":"ok"}`. A failed schema or connectivity check returns 503. The check has a two-second deadline and returns no database details.

Use `docker compose down` to stop the stack and keep its named volume. The local password in Compose is for this isolated development database only. The stack does not publish a database port or mount any Mac library files.

## Working without Docker

Use Go 1.26 or later and a dedicated PostgreSQL database. Run these commands in `server/` with `DATABASE_URL` supplied through the environment. Use a PostgreSQL connection string accepted by pgx. The migration job needs permission to create tables. The readiness check requires schema usage and read access to the team tables. Development membership operations also need insert and update privileges. Use separate roles outside local development.

```sh
go run ./cmd/foglio migrate
go run ./cmd/foglio
```

The default HTTP address is `127.0.0.1:8788`. The container sets `HTTP_ADDR=:8788` so the published port can reach it. Terminating the process allows up to ten seconds for requests to complete. A deployment must run the migration job before serving traffic.

## Tests and schema changes

```sh
go vet ./...
go test -race ./...
```

Set `TEST_DATABASE_URL` to a disposable PostgreSQL database to include integration tests. Each test creates and drops its own schema. The suite checks migrations, permissions, multiple organizations, invitations, expiration and membership removal. It never defaults to `DATABASE_URL`. The [backend workflow](../.github/workflows/server.yml) runs the database tests and checks the packaged API with Compose.

To exercise the Swift HTTP client against a separate disposable API, set `FOGLIO_TEST_API_PORT` to its loopback port when running `make dev-test` on the Mac. The test creates two random device identities, an organization, two teams and an invite. It rejects the normal development port 8788 and skips this check when the variable is unset.

Add versioned SQL files with Goose Up and Down sections in `internal/database/migrations/`. Change queries in `internal/database/queries/`, run `sqlc generate` with sqlc 1.32.0 from this directory and commit the resulting `internal/database/db/` files.

## Membership model

A user is identified by the pair of issuer and subject. Email can change. Roles belong to organization memberships. Teams have distinct ticket keys within each organization, and a team member must also belong to that team's organization. Removing an organization membership removes the associated team grants. Rejoining requires explicit team membership again.

The local Compose override enables `FOGLIO_LOCAL_DEV=1` on the API. This is a loopback-only development mode. Never enable it on a public or shared deployment. The client generates a random 32-byte credential and sends it as a hex bearer token. The server maps its SHA-256 digest to a device user and checks membership for each operation. A new device is registered on its first successful write. BizAuth sign-in is pending.

Creating an organization also creates its first team. Owners and admins can create teams and issue single-use codes for teams they belong to. The server stores SHA-256 digests of random 32-byte invite codes. Accepting a code within seven days grants organization membership and access to that team in a single transaction. Existing roles are preserved. Email delivery and public invite links are pending.

## Organization member API

These routes use the same development credential and transaction as the rest of the workspace API. The URL identifies the target. The caller always comes from the bearer credential.

| Method and path | Access | Result |
| --- | --- | --- |
| `GET /v1/orgs/{org}/members` | Any member of that organization | `200` with `members` ordered by join time and user ID. Each item contains `userId`, `role`, `joinedAt` and `isCurrentUser`. |
| `PATCH /v1/orgs/{org}/members/{user}` | Owners and admins can promote members. Only owners can demote admins. | Send `{"role":"admin"}` or `{"role":"member"}`. Success returns `204`. |
| `DELETE /v1/orgs/{org}/members/{user}` | Owners can remove admins or members. Admins can remove members. | Send an empty body. Success returns `204` and revokes all team memberships in that organization. |

Owners are protected. A caller cannot change their own role or remove themselves. A nonmember gets `403`. Only an authorized manager can learn that a target has no membership through a `404` response. Refresh the directory after a successful change.

Migration 00003 adds `org_member_events`. The workspace API writes an event in the same transaction as each new organization grant, role change or removal. Existing grants are left in place without backfilling history. Repeating a grant or requesting the same role produces no extra event. SQL edits made outside the API bypass this history.
