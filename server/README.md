# Foglio team API

Start with the [contributor setup guide](../docs/local-development.md). Before changing code, read [how we work on the backend](CONTRIBUTING.md). The [HTTP contract](../contracts/openapi.yaml) covers readiness, GitHub webhooks and development-only organization, team, invite, task and note routes. Membership, team tasks and team notes are stored in PostgreSQL. Foglio Dev syncs team tasks and notes, and shows comments and notifications, through these routes. The personal library, attachments and agent connections remain on the Mac.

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

The default HTTP address is `127.0.0.1:8788`. The container sets `HTTP_ADDR=:8788` so the published port can reach it. Terminating the process allows up to ten seconds for requests to complete. A deployment must run the migration job before serving traffic. The [hosting guide](../docs/deploy-server.md) covers the rest.

## Reading the log

The server writes one JSON line per request with its route, status, time in milliseconds and `request_id`. The same ID is in the `X-Request-Id` response header, so you can find everything that happened in one request:

```sh
docker compose -f compose.yaml -f compose.dev.yaml logs api | grep <request-id>
```

A failure has a `cause`, which starts with the query that failed, such as `UpdateNote: database error 40P01: deadlock detected`. It never contains what people wrote, so an error that Foglio does not recognize shows only its Go type. URLs are left out because they can hold a sign-in code. Passing health checks are not logged.

When a request runs out of time, the answer is `503` and the `cause` ends in `timed out`. At the start and every five minutes the server also measures how long the database takes to answer. It warns with `database is slow to answer` from 50 milliseconds, which usually means that the two run in different regions.

## Tests and schema changes

From the repository root:

```sh
make server-check
```

This lints the code and runs every test against a throwaway PostgreSQL in Docker. `make server-test` runs only the tests. Without Docker, set `TEST_DATABASE_URL` to a disposable PostgreSQL database. Database tests fail when there is none, and `go test -short ./...` skips them. Each test creates and drops its own schema. The suite checks migrations, permissions, multiple organizations, invitations, expiration and membership removal. It never defaults to `DATABASE_URL`. The [backend workflow](../.github/workflows/server.yml) runs the database tests and checks the packaged API with Compose.

To exercise the Swift HTTP client against a separate disposable API, set `FOGLIO_TEST_API_PORT` to its loopback port when running `make dev-test` on the Mac. The test creates two random device identities, an organization, two teams and an invite, then syncs tasks and notes between two libraries and exchanges comments and notifications. It rejects the normal development port 8788 and skips this check when the variable is unset.

Add versioned SQL files with Goose Up and Down sections in `internal/platform/database/migrations/`. Change queries in `internal/platform/database/queries/`, run `sqlc generate` with sqlc 1.32.0 from this directory and commit the resulting `internal/platform/database/db/` files.

## Membership model

A user is identified by the pair of issuer and subject. Names and emails can change, and never identify anyone. Roles belong to organization memberships. Teams have distinct ticket keys within each organization. A team created without one gets a free key from its name, such as `PLAT` or `PLAT2`. Keys are the prefix of ticket IDs, and a team member must also belong to that team's organization. Removing an organization membership removes the associated team grants. Rejoining requires explicit team membership again.

The local Compose override enables `FOGLIO_LOCAL_DEV=1` on the API. This is a loopback-only development mode. Never enable it on a public or shared deployment. The client generates a random 32-byte credential and sends it as a hex bearer token. The server maps its SHA-256 digest to a device user and checks membership for each operation. A new device is registered on its first successful write.

## Sign-in

A shared server needs real accounts. Set both values to serve the team routes to people who signed in:

| Variable | Value |
| --- | --- |
| `FOGLIO_SIGN_IN_ISSUER` | The `https` address of an OpenID Connect provider, exactly as its tokens write `iss`. |
| `FOGLIO_SIGN_IN_AUDIENCE` | The `aud` value the provider puts in access tokens for this API. |

- **Tokens:** the server accepts RS256 access tokens with the right issuer, audience, expiry and signature. It refuses tokens bound to a key (`cnf`), because it does not check those proofs.
- **Keys:** the server finds the provider's keys through its discovery document and keeps them for an hour. A new key ID makes it look again, at most every 30 seconds.
- **`401` or `503`:** `401` means sign in again. `503` means the provider could not be asked, so the token may still be good.
- **People:** the first request creates the user. `GET /v1/me` returns their ID, name and email. Name and email come from the token's `name` and `email` claims, and a token without them keeps the last known ones. Other members of an organization can see both.
- **Device keys:** they never work with real sign-in. The server does not start if `FOGLIO_LOCAL_DEV=1` is set too. With neither, it serves only the health check and any webhook.

To try a provider with the local stack, set both values and an empty `FOGLIO_LOCAL_DEV=` in `.env`, then run `make dev-backend`. [`.env.example`](../.env.example) lists every setting.

Creating an organization also creates its first team. Owners and admins can create teams and issue single-use codes for teams they belong to. The server stores SHA-256 digests of random 32-byte invite codes. Accepting a code within seven days grants organization membership and access to that team in a single transaction. Existing roles are preserved. Email delivery and public invite links are pending.

Owners and admins can rename an organization with `PATCH /v1/orgs/{org}`, and a team they belong to with `PATCH /v1/teams/{team}`. Both take `{"name":"New name"}` and return the caller's memberships. A team's ticket key never changes, because branch names and pull requests use it.

## Organization member API

These routes use the same credential and transaction as the rest of the workspace API. The URL identifies the target. The caller always comes from the bearer credential.

| Method and path | Access | Result |
| --- | --- | --- |
| `GET /v1/orgs/{org}/members` | Any member of that organization | `200` with `members` ordered by join time and user ID. Each item contains `userId`, `role`, `joinedAt` and `isCurrentUser`, plus `name` and `email` when they are known. |
| `PATCH /v1/orgs/{org}/members/{user}` | Owners and admins can promote members. Only owners can demote admins. Only the owner can make someone the owner. | Send `{"role":"admin"}`, `{"role":"member"}` or `{"role":"owner"}`. Success returns `204`. |
| `DELETE /v1/orgs/{org}/members/{user}` | Owners can remove admins or members. Admins can remove members. | Send an empty body. Success returns `204` and revokes all team memberships in that organization. |
| `DELETE /v1/orgs/{org}/membership` | Any member except the owner | Leave the organization and every team in it. Send an empty body. Success returns `200` with the caller's remaining memberships. The owner gets `409` until someone else owns it. |
| `PUT /v1/teams/{team}/members/{user}` | Owners and admins who are on the team | Add someone from the organization to the team without an invite code. Send an empty body. Success returns `204`, also when they are already on it. |
| `DELETE /v1/teams/{team}/members/{user}` | Owners who are on the team can remove admins or members. Admins on it can remove members. | Take someone off this team only. Send an empty body. Success returns `204`. |
| `DELETE /v1/teams/{team}/membership` | Any member of the team | Leave this team only. Send an empty body. Success returns `200` with the caller's remaining memberships. The last person on a team gets `409`. |

The owner is protected: nobody else can change their role or remove them. To hand over an organization, the owner sends `{"role":"owner"}` for another member and becomes an admin in the same transaction, so an organization always has exactly one owner. A caller cannot change their own role or remove themselves. A nonmember gets `403`. Only an authorized manager can learn that a target has no membership through a `404` response. Refresh the directory after a successful change.

Leaving or being taken off a team keeps the tasks, notes and comments the person created, and tasks stay assigned to them. It removes their task subscriptions and inbox for that team, and the invite codes they issued for it stop working. The team routes never leave a team without a member, because nobody could open it afterwards, not even the owner. Removing someone from the organization, or their leaving it, can still do so.

Migration 00003 adds `org_member_events`. The workspace API writes an event in the same transaction as each new organization grant, role change or removal. Existing grants are left in place without backfilling history. Handing over an organization writes two events, one for the former owner and one for the new one. Repeating a grant or requesting the same role produces no extra event. SQL edits made outside the API bypass this history.

## GitHub webhooks

`POST /v1/webhooks/github` stores pull request and review changes from GitHub. The route exists only when `GITHUB_WEBHOOK_SECRET` is set to at least 32 characters. It does not depend on `FOGLIO_LOCAL_DEV`. GitHub signs each request with that secret, and the server rejects a missing or wrong signature before parsing the body.

Subscribe to `pull_request` and `pull_request_review` with the content type `application/json`. When a GitHub App is set up, `installation` and `installation_repositories` make the server ask GitHub which repositories are still shared. Other signed events, including `ping`, return `204` and are ignored. A repeated `X-GitHub-Delivery` ID also returns `204` and changes nothing. If saving fails the server returns `500`, or `503` when it ran out of time, and forgets the ID, so the event can be redelivered from GitHub.

To try it with a test repository you administer, create a secret in the ignored `.env` file at the repository root. Compose reads it when `make dev-backend` starts the API.

```sh
echo "GITHUB_WEBHOOK_SECRET=$(openssl rand -hex 32)" >> .env
make dev-backend
gh extension install cli/gh-webhook
gh webhook forward --repo=OWNER/TEST-REPO --events=pull_request,pull_request_review \
  --url=http://127.0.0.1:8788/v1/webhooks/github --secret="$(sed -n 's/^GITHUB_WEBHOOK_SECRET=//p' .env)"
```

Leave the last command running, then open or edit a pull request in that repository. Forwarding adds a temporary webhook to the repository and is for development only. It covers repository webhooks, not GitHub App events. Browse the result in the `github_pull_requests` table with `make dev-db`.

### Connect GitHub

An organization connects GitHub through a GitHub App that can only read pull requests, repository details and organization members. To register one for development, run `make github-app` and choose **Create GitHub App** in the browser. It saves these settings in the ignored `.env` file. Run `make dev-backend` afterwards. An app made this way can only be installed on your own GitHub account.

| Setting | Value |
| --- | --- |
| `GITHUB_APP_SLUG` | The name in `github.com/apps/<slug>`. |
| `GITHUB_APP_CLIENT_ID`, `GITHUB_APP_CLIENT_SECRET` | From the app's settings page. |
| `GITHUB_APP_PRIVATE_KEY` | The PEM file, or its base64 on one line. |
| `FOGLIO_PUBLIC_URL` | Where a browser reaches this server. The default is `http://127.0.0.1:8788`. Other addresses need `https`. |

For a hosted server, run `make github-app PUBLIC_URL=https://foglio.example.com` with its address. This app is public, so anyone can install it on their own GitHub account, and its webhook is on. The settings, with `FOGLIO_PUBLIC_URL` and `GITHUB_WEBHOOK_SECRET`, are saved in the ignored `.env.hosted` file. Add them to the server's settings, deploy it, and delete the file. Connecting GitHub to an organization also needs sign-in, so the pages stay off until the server has it.

To register one by hand, use the callback URL `<public URL>/v1/github/callback`, the setup URL `<public URL>/v1/github/setup` with **Redirect on update**, and the webhook URL `<public URL>/v1/webhooks/github`. Leave **Request user authorization during installation** off. Grant read access to pull requests and to organization members, and subscribe to `pull_request` and `pull_request_review`. Under **Where can this GitHub App be installed?**, choose **Any account**.

| Method and path | Access | Result |
| --- | --- | --- |
| `GET /v1/orgs/{org}/github` | Members | Connected accounts. Owners and admins also see the shared repositories. |
| `POST /v1/orgs/{org}/github/connect` | Owners | A link to open in a browser. It works once, for 15 minutes. |
| `POST /v1/orgs/{org}/github/refresh` | Owners and admins | Asks GitHub what is shared now. |
| `DELETE /v1/orgs/{org}/github/{installation}` | Owners | Disconnects an account and removes its pull requests from every team. |

The browser signs in to GitHub first. If the app is already installed, the person chooses one of those accounts. Otherwise GitHub asks which repositories to share. Both end on a page that names the Foglio organization. Nothing is saved until the person chooses **Connect** there. They must own the GitHub account, or be an owner of the GitHub organization. Repositories the account shares later appear without another check, so only someone who controls the whole account may connect it. GitHub sign-in tokens are used for that check and never stored.

### Link pull requests to tasks

An owner or admin connects a shared repository to a team they belong to. A pull request is then linked to a task when its title, description or branch contains the ticket ID, such as `PLAT-42` or `feature/plat-42-search`. This also works when the pull request came before the task. Linked pull requests are part of each task as `pullRequests`, and a change to one sends the task in the change feed again.

Foglio also asks GitHub every two to three minutes for pull requests that changed in connected repositories, so a missed event is not lost. Each check covers the 100 most recently updated ones. Large servers check up to 20 repositories a minute, oldest first, and fewer while many reviews have to be loaded. This needs the GitHub App and works without webhooks.

| Method and path | Access | Result |
| --- | --- | --- |
| `GET /v1/teams/{team}/repositories` | Team members | Connected repositories. |
| `PUT /v1/teams/{team}/repositories/{repository}` | Owners and admins on the team | Connect by GitHub's numeric ID. Loads the 100 most recently updated pull requests, with reviews for up to 30 that mention one of the team's tickets. |
| `DELETE /v1/teams/{team}/repositories/{repository}` | Owners and admins on the team | Disconnect by GitHub's numeric ID and remove its links. |
| `POST /v1/teams/{team}/tasks/{task}/pull-requests` | Team members | Link by URL. |
| `DELETE /v1/teams/{team}/tasks/{task}/pull-requests/{repository}/{number}` | Team members | Unlink. Later events do not add it again. |

The last two need an `Idempotency-Key` header, like other task writes. Links never move a task to another column.

The server saves events from every repository that signs with the secret, but only shows them to teams that connected the repository. Connections made before migration `00008` did not need GitHub's approval and stay until someone disconnects them. Pull requests received before migration `00007` are linked after their next event.

## Team tasks and changes

These routes use the same development credential. Every route checks that the caller belongs to the team. The [contract](../contracts/openapi.yaml) lists the fields and limits.

| Method and path | Result |
| --- | --- |
| `GET /v1/teams/{team}/members` | The people a task can be assigned to, with the same fields as the organization's member list. |
| `GET /v1/teams/{team}/statuses` | The board columns in order. |
| `POST /v1/teams/{team}/statuses` | Owners and admins: add a column after the others of its category. |
| `PATCH /v1/teams/{team}/statuses/{status}` | Owners and admins: rename, color or move a column. |
| `DELETE /v1/teams/{team}/statuses/{status}?moveTo=<status>` | Owners and admins: delete a column and move its tasks. |
| `GET /v1/teams/{team}/labels` | The team's labels by name. |
| `POST /v1/teams/{team}/labels` | Add a label. |
| `PATCH /v1/teams/{team}/labels/{label}` | Rename or color a label. |
| `DELETE /v1/teams/{team}/labels/{label}` | Delete a label and take it off every task. |
| `GET /v1/teams/{team}/projects` | The projects this team is part of. |
| `POST /v1/teams/{team}/projects` | Add a project. |
| `PATCH /v1/teams/{team}/projects/{project}` | Edit a project's name, description, status, lead or dates. |
| `DELETE /v1/teams/{team}/projects/{project}` | Owners and admins: delete a project. Its tasks stay. |
| `PUT /v1/teams/{team}/projects/{project}/teams/{other}` | Owners and admins on both teams: share a project. |
| `DELETE /v1/teams/{team}/projects/{project}/teams/{other}` | Owners and admins on both teams: stop sharing it. |
| `GET /v1/teams/{team}/tasks/{task}/comments?after=<comment>` | A task's comments, oldest first, 100 at a time. |
| `POST /v1/teams/{team}/tasks/{task}/comments` | Comment on a task or reply. |
| `PATCH /v1/teams/{team}/comments/{comment}` | The author can edit the text. Anyone can resolve or reopen a thread. |
| `DELETE /v1/teams/{team}/comments/{comment}` | The author, owners and admins: delete a comment. |
| `GET /v1/teams/{team}/cycles` | The team's cycles by date. |
| `POST /v1/teams/{team}/cycles` | Add a cycle. |
| `PATCH /v1/teams/{team}/cycles/{cycle}` | Rename a cycle or change its dates. |
| `DELETE /v1/teams/{team}/cycles/{cycle}` | Owners and admins: delete a cycle. Its tasks stay. |
| `GET /v1/inbox?before=<id>` | Your notifications from every team, newest first, with the number of unread ones. |
| `PATCH /v1/inbox/{notification}` | Mark one as read or unread. |
| `POST /v1/inbox/read` | Mark every one up to an ID as read. |
| `GET`, `PUT` or `DELETE /v1/teams/{team}/tasks/{task}/subscription` | See who follows a task, follow it or stop. |
| `GET /v1/teams/{team}/changes?after=<cursor>` | Up to 100 items changed since the cursor, each with its current content. |
| `POST /v1/teams/{team}/tasks` | Create a task with an ID chosen by the client. The server assigns the ticket number. |
| `PATCH /v1/teams/{team}/tasks/{task}` | Change the fields that are sent. |
| `DELETE /v1/teams/{team}/tasks/{task}` | Move a task to the trash. With `?permanent=true`, delete one that is in the trash, and its history. |
| `GET /v1/teams/{team}/tasks/trash` | The 200 tasks deleted last, newest first. |
| `POST /v1/teams/{team}/tasks/{task}/restore` | Take a task out of the trash. |
| `GET /v1/teams/{team}/tasks/{task}/history?before=<seq>` | Who created the task and what each edit changed, 50 at a time, newest first. |

Each write needs an `Idempotency-Key` header with a new UUID. Reuse it when retrying. A repeated operation returns the current item and changes nothing.

Edits to different fields are all kept. For the same field, the last write to reach the server wins. A description edit also sends `baseVersion`. If someone changed the description after that version, the server returns `412` and saves nothing from the request.

Only a story can have sub-items, one level deep. The server refuses a story with a parent, a parent that is not a story, and turning a story with sub-items into a task or bug. It checks this only when `type` or `parentId` changes, so tasks saved before the rule stay editable.

To catch up, start at cursor 0, apply each page, save its `cursor` and continue while `hasMore` is true. An item without content was deleted. Changes are never pruned, so an old cursor always works. Add `kind`, as in `?after=40&kind=note`, to read only some kinds. Keep a separate cursor for each combination.

In the change feed, a task in the trash looks deleted, so an app from before the trash does not show it as a normal card. Edits to it return `404`. Its links stay hidden until it is restored, and sub-items of a story in the trash stay on the board. The server does not empty the trash.

A team has up to 20 columns. `backlog`, `todo`, `in_progress` and `done` can be renamed but not deleted, because older apps know only those. The category of a column cannot change. The change feed sends the whole list as one item of kind `status`, whose ID is the team's.

`blockedBy`, `relatesTo` and `duplicates` link tasks. Two tasks have one relation at most, so a new one replaces the old one from either side, and both tasks are sent again. Only blockers are checked for a circle. Marking a duplicate does not cancel it.

Labels belong to a team, and anyone in it can edit them. A task lists their names. A name in another case is the same label, and a name that is new creates one, so older apps need no change. Renaming or deleting a label sends every task that has it again.

A project belongs to an organization, and several of its teams can share it. An edit reaches every one of them. Like labels, a task carries the project's name, and a new name creates a project.

Comments have threads one level deep. Deleting a comment that has replies clears its text and keeps the thread. Comments are hidden while their task is in the trash.

Cycles in a team cannot overlap. Their dates are calendar days, so each Mac works out which one is running. Unfinished tasks stay in a cycle when it ends.

People follow a task when they create it, are assigned to it or comment on it. Followers get a notification for a new assignee, a new status, a comment or a reply, except for their own. Someone who stops following is not subscribed again automatically. A notification that was read is removed after 90 days.

A due date is a day, `dueOn`. Older apps send and read `dueAt`, a moment, and the server keeps the two together. `createdBy`, `startedAt`, `completedAt` and `canceledAt` are set by the server. Migration `00012` fills in `createdBy` and `dueOn` for older tasks. It cannot know when they started, so `startedAt` stays empty.

Migration `00011` adds the history. Edits made before it are not in it. A status keeps the name it had at the time, and a parent or blocker keeps its ticket number. For a description, only the fact that it changed is saved.

## Team notes

Notes use the same operation IDs and change feed as tasks.

| Method and path | Result |
| --- | --- |
| `POST /v1/teams/{team}/notes` | Create a Markdown note with an ID chosen by the client. |
| `PATCH /v1/teams/{team}/notes/{note}` | Change the fields that are sent. Use `trashed` to move a note to or from the trash. |
| `DELETE /v1/teams/{team}/notes/{note}` | Permanently delete a note that is in the trash. |

A body edit also sends `baseVersion`. If the body changed after that version, the saved text stays and the incoming text becomes a separate note with `conflictOf` set. Its ID is the operation ID, so a retry finds the same copy. The response includes it as `conflictCopy`.

Folders are names on each note. Attachments are not uploaded. The server does not empty the trash. Foglio Dev deletes a note for good ten days after it was trashed.
