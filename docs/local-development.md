# Run Foglio locally

Use **Foglio Dev** for organization and team work. It runs alongside the regular Mac app and keeps its own library, preferences and agent socket. The development API stores memberships and invitations. Notes and tasks stay on each Mac, even when a team is connected.

## Set up a Mac

Use macOS 14 or newer with Swift 6, Go 1.26 or newer, and Docker Desktop with Compose v2. The Mac build is tested on Apple silicon. No cloud account, database installation, secrets file or BizAuth configuration is needed.

1. Install Xcode or run `xcode-select --install` for Apple’s Command Line Tools.
2. Install [Go](https://go.dev/dl/) and [Docker Desktop](https://docs.docker.com/desktop/setup/install/mac-install/). Open Docker Desktop and wait for its engine to start.
3. Check out the branch you’re working on. Run these commands from the directory containing the root `Makefile`.

```sh
swift --version
go version
docker compose version
docker info >/dev/null
make dev
```

The first run downloads dependencies, starts PostgreSQL 17, initializes the database, builds the API and opens `build/Foglio Dev.app`. The terminal should show `{"status":"ok"}`. If you only need the Swift app, `make dev-app` works without Go or Docker. Choose **Continue in Personal** to work offline.

## Try the team workflow

On first launch, choose Personal, create an organization or join with an invite code. You can reach both organization actions later in **Settings → Organizations**. Your existing personal library stays in place.

![Foglio Dev welcome screen with Personal, Create an organization and Join an organization](images/dev-welcome.png)

1. Choose **Create organization**. Enter an organization name and first team name. **Team ID** is optional and becomes the prefix of ticket IDs, as in `PLAT-1`. Leave it blank and the server makes one from the team name that no other team in the organization uses. Your own ID must start with a letter and contain up to 12 letters or digits.
2. Check the **top of the sidebar** for the team and organization. **Connected** means Foglio verified membership with the local API. Notes and tasks are local, so two members can have different content and local ticket numbers.
3. Add a note and task. Use the sidebar switcher to return to Personal, then switch back. The team’s note and task should reappear. Calendar and agent access stay in Personal.
4. Open **Settings → Organizations**. Owners and admins can create more teams and select **Invite** for a team they belong to. The single-use code grants member access to that organization and team for the person who redeems it. The code expires after seven days.
5. To try joining on one Mac, run `make dev-invite` while the server is running. Paste the printed code into **Join organization**. You should see **Demo Studio → Design** as a member. Your other teams remain in the switcher.

![Organizations settings with the current team and organization, membership roles and available actions](images/dev-organizations.png)

Each `make dev-invite` run creates a new demo organization with a disposable owner in your local database. The helper discards the owner credential. Use **Create organization** in the app to try owner controls. Invite codes work only against the database that issued them. A colleague running their own Docker stack has an independent database.

## Browse PostgreSQL

1. Start Docker Desktop and run `make dev-db` from the repository root. The command reuses the running development stack or starts it on a fresh Mac. After pulling backend changes, run `make dev-backend` to rebuild the API and apply pending migrations.
2. [Open Adminer](http://127.0.0.1:8790/?pgsql=postgres&username=foglio&db=foglio) and enter the local password `foglio-local`. For a blank login form, select **PostgreSQL**, set **Server** to `postgres`, and use `foglio` for both **Username** and **Database**.
3. Choose **Database schema** for the live diagram. Select a table and choose **Select data** to browse rows. The [schema guide](database-schema.md) explains the keys and deletion rules.
4. Choose **SQL command** to try the read-only query below. It includes teams with zero members.

```sql
SELECT o.name AS organization, t.name AS team, t.ticket_key,
       count(tm.user_id) AS member_count
FROM organizations o
JOIN teams t ON t.org_id = o.id
LEFT JOIN team_members tm ON (tm.org_id, tm.team_id) = (t.org_id, t.id)
GROUP BY o.id, t.id
ORDER BY o.name, t.name;
```

Adminer is optional and listens only on `127.0.0.1:8790`. PostgreSQL stays inside Docker. **Adminer edits affect the actual development database** and can bypass the API's membership checks. Avoid editing membership rows by hand. Log out and run `make dev-db-stop` when finished.

## Everyday commands

Quit Foglio Dev with **⌘Q** before rebuilding the app. Closing the window leaves the old process running. Run the following from the repository root.

| Command | What it does |
| --- | --- |
| `make dev` | Rebuild and start the local backend, check readiness and open Foglio Dev. |
| `make dev-app` | Rebuild and open Foglio Dev, reusing a running backend if available. |
| `make dev-backend` | Start or rebuild the database and API without opening the app. |
| `make dev-db` | Start the local Adminer database browser. |
| `make dev-db-stop` | Stop only Adminer. |
| `make dev-invite` | Create a demo team and print one invite code on macOS. |
| `make dev-stop` | Stop the Compose stack and preserve the database volume. |
| `make dev-test` | Run Swift checks including onboarding, team isolation, access changes and offline recovery. |
| `make test` | Run the regular app and connector checks. |
| `go test -C server ./...` | Run Go tests. Database tests require an explicit disposable database. |

See the [backend guide](../server/README.md) for SQL generation and PostgreSQL integration tests. For native UI previews, follow [the screenshot guide](images/README.md). For the landing page, see [website development](../website/README.md).

## What persists

| Data | Location |
| --- | --- |
| Personal development notes and tasks | `~/Library/Application Support/Foglio Dev/` |
| Team notes and tasks | `teams/<team UUID>/` under that directory |
| Selected team and onboarding choice | macOS preferences for `com.priyadharshan.foglio.dev` |
| Local device credential | macOS login Keychain, service `com.priyadharshan.foglio.dev`, account `local-workspaces` |
| Organizations, teams, memberships, role history and hashed invite codes | Docker volume `foglio-team_team-db` |

Use **Settings → Data & storage** to locate or export the active library. A library export excludes the Keychain credential and database. Deleting the credential loses access to its memberships. Deleting the Docker volume removes the organization records needed to reopen those teams. Keep both when restarting or updating. Separate checkouts on the same Mac share these development resources.

## Troubleshooting

```sh
docker compose -f compose.yaml -f compose.dev.yaml ps -a
docker compose -f compose.yaml -f compose.dev.yaml logs --tail 60 migrate api
curl --noproxy '*' -fsS http://127.0.0.1:8788/healthz
```

- **Docker unavailable** — open Docker Desktop, wait for `docker info` to succeed and rerun `make dev-backend`. The `migrate` container should exit with code 0. PostgreSQL stays on the private Compose network.
- **Port 8788 occupied** — inspect `lsof -nP -iTCP:8788 -sTCP:LISTEN` and the Compose status above. Reuse a healthy Foglio Dev stack. Leave unrelated listeners running.
- **Healthy API but no organizations** — use `make dev-backend` to enable the local development routes. Plain `docker compose up` serves the health check alone. Allow Foglio Dev to access its login Keychain item when prompted. Refresh in **Settings → Organizations**.
- **Offline on launch** — start the backend and choose **Retry connection**, or open Personal. Foglio checks access before restoring a team after a restart.
- **Missing onboarding** — check that the window belongs to **Foglio Dev**. First-run choices are remembered. Use **Settings → Organizations** to create or join another organization.
- **Swift build errors** — check `xcode-select -p` and `xcrun --sdk macosx --show-sdk-version`. Use a Swift 6 toolchain with the SwiftUI macros installed. The build helper also handles standalone macOS 27 tools with an installed macOS 26 SDK. In a restricted runner reporting `sandbox_apply: Operation not permitted`, use `FOGLIO_DISABLE_SWIFT_SANDBOX=1 make dev-test` for this trusted checkout.
