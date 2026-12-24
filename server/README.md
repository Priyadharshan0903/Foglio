# Foglio team API

The Go service is the first piece of team mode. It serves only [the health check](../contracts/openapi.yaml). The Mac app and FoglioMCP still use the personal library and never contact this service. Signing in, invitations and sync are future work.

## Local development

On macOS, `make dev` at the repository root starts the backend and opens the isolated Foglio Dev app. `make dev-backend` starts only the services. Both commands use [compose.dev.yaml](../compose.dev.yaml) with Docker Desktop and Go 1.26+. Go builds a static Linux binary on the host, so Docker needs only that binary and the official PostgreSQL image from Amazon ECR. `make dev-stop` stops this stack without deleting its database. The two Compose configurations share the same local volume and port.

From the repository root, run the following with Docker Compose v2 or later.

```sh
docker compose up --build
```

Compose starts PostgreSQL 17 on a private network, runs the embedded Goose migrations to completion, then starts the API on loopback. In another terminal, run `curl -i http://127.0.0.1:8788/healthz`. Expect HTTP 200 and `{"status":"ok"}`. A failed schema or connectivity check returns 503. The check has a two-second deadline and returns no database details.

Use `docker compose down` to stop the stack and keep its named volume. The local password in Compose is for this isolated development database only. The stack does not publish a database port or mount any Mac library files.

## Working without Docker

Use Go 1.26 or later and a dedicated PostgreSQL database. Run these commands in `server/` with `DATABASE_URL` supplied through the environment. Use a PostgreSQL connection string accepted by pgx. The migration job needs permission to create tables. The API role needs schema usage and read access to the five team tables. Use separate roles outside local development.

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

Set `TEST_DATABASE_URL` to a disposable PostgreSQL database to include the integration test. It creates a unique schema, checks readiness before and after two migration runs, exercises the membership constraints and drops that schema. It never defaults to `DATABASE_URL`. The [backend workflow](../.github/workflows/server.yml) runs the database tests and checks the packaged API with Compose.

Add versioned SQL files with Goose Up and Down sections in `internal/database/migrations/`. Change queries in `internal/database/queries/`, run `sqlc generate` with sqlc 1.32.0 from this directory and commit the resulting `internal/database/db/` files.

## Membership model

A user is identified by the pair of issuer and subject. Email can change. Roles belong to organization memberships. Teams have distinct ticket keys within each organization, and a team member must also belong to that team's organization. Removing an organization membership removes the associated team grants. Rejoining requires explicit team membership again.

The membership query takes an internal user ID. A future authenticated handler must obtain this ID from the verified identity. No request can select an identity or access these rows over HTTP today.
