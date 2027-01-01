# Run Foglio locally

Use **Foglio Dev** for organization and team work. It runs alongside the regular Mac app and keeps its own library, preferences and agent socket. The development API stores memberships, invitations, team tasks and team notes. Your Personal library stays on your Mac.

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

### Sign in with a real account

Foglio Dev normally needs no account. To use one, register the Mac app with an OpenID Connect provider first:

- It is a **public native client**, which has no secret, and uses the authorization code flow with PKCE (S256).
- Its callback address is `com.priyadharshan.foglio.dev:/oauth/callback`.
- It may ask for the scopes `openid profile email offline_access`.

Then put these in `.env`, and see [`.env.example`](../.env.example) for what each one means:

```sh
FOGLIO_SIGN_IN_ISSUER=https://accounts.example.com
FOGLIO_SIGN_IN_CLIENT_ID=your-client-id
FOGLIO_SERVER_URL=https://foglio.example.com
```

Quit Foglio Dev and run `make dev-app`. It prints the provider and server it built in. **Sign in** then opens the browser, and new people can create an account there. The tokens are kept in your login keychain. Leave out `FOGLIO_SERVER_URL` to use the server on this Mac, which then needs [the same provider](../server/README.md#sign-in).

### Work without an account

Leave `FOGLIO_SIGN_IN_CLIENT_ID` and `FOGLIO_SERVER_URL` empty in `.env`, or remove them if you tried a real account, and run `make dev-app` again. Foglio Dev then uses the server on this Mac, and a random device key in your login keychain decides which teams you see. There are no sign-in pages in this mode.

**Teams made this way are not moved to an account.** They belong to the device key and are meant as test data, so they are missing after you sign in. The sign-in page says so when this Mac has any. Nothing is deleted:

- Their tasks and notes stay in `~/Library/Application Support/Foglio Dev/teams`, and in the database of the server that made them.
- To open them again, go back to working without an account, as described above, and start the same server. The device key stays in your keychain.
- To keep something, copy it into Personal or your new team first.

### Create a team

1. Choose **Create organization**. Enter an organization name and first team name. **Team ID** is optional and becomes the prefix of ticket IDs, as in `PLAT-1`. Leave it blank and the server makes one from the team name that no other team in the organization uses. Your own ID must start with a letter and contain up to 12 letters or digits.
2. Check the **top of the sidebar** for the team and organization. **Connected** means Foglio reached the local API. Team tasks and notes are shared, and the server gives each task its ticket number.
3. Add a note and task. Use the sidebar switcher to return to Personal, then switch back. The team’s note and task should reappear. Calendar and agent access stay in Personal.
4. Open **Settings → Organizations**. Owners and admins can create more teams and select **Invite** for a team they belong to. The single-use code grants member access to that organization and team for the person who redeems it. The code expires after seven days. **Members** lists who is in the organization. Owners can change or remove admins and members, and admins can do that for members. Without an account nobody has a name, so each person has a short code. Yours is beside **You**.
5. Use **•••** beside a team to see who is on it, rename it or leave it. Owners and admins on the team can add someone from the organization there without a code, or take them off that team only. **•••** at the bottom of an organization renames or leaves it. A team’s ID never changes. The last person on a team cannot leave it. The owner cannot leave an organization until they choose **Make owner…** in another member’s role menu, which makes them an admin.
6. To try joining on one Mac, run `make dev-invite` while the server is running. Paste the printed code into **Join organization**. You should see **Demo Studio → Design** as a member. Your other teams remain in the switcher.

![Organizations settings with the current team and organization, membership roles and available actions](images/dev-organizations.png)

Each `make dev-invite` run creates a new demo organization with a disposable owner in your local database. The helper discards the owner credential. Use **Create organization** in the app to try owner controls. Invite codes work only against the database that issued them. A colleague running their own Docker stack has an independent database.

## How team tasks sync

Foglio sends your changes about a second after you make them and checks for teammates’ changes every five seconds while it is the active app. The first time a team syncs, tasks that were only on this Mac are uploaded. Some may get a new ticket number if a teammate’s task already has theirs.

- **Offline:** keep working. Changes are saved on this Mac and sent later. A new task shows `PLAT-?` until the server numbers it.
- **Two people edit one task:** changes to different fields are both kept. For the same field, the last one to reach the server wins.
- **Two people edit one description:** the task keeps the first one saved. The other person’s text goes into a note, with a link in the sidebar.
- **Labels:** the team shares one list with a color for each label. Open **Settings › Tasks › Manage labels…** to add, rename, color or delete one, or type a new name on a task. Changing the list needs a connection. A new name or a deleted label changes every task that uses it.
- **Projects:** press **+** beside **Projects** in the sidebar to add one with a description, status, lead and dates. Right-click a project to edit it. A name typed on a task also makes a project. Owners and admins can share a project with their other teams, or delete it, which leaves its tasks without a project. Logos stay on each Mac.
- **Cycles:** open **Settings › Tasks › Manage cycles…** to add or edit one. Each has a number, a first and last day, and a name if you want. Cycles of a team cannot overlap. Choose a task’s cycle in its editor and narrow the board with the **Cycle** filter. Your Mac’s date decides which one runs now. Unfinished tasks stay in their cycle when it ends. Owners and admins can delete a cycle, which leaves its tasks without one.
- **Two people change the labels or links of one task:** what both added is kept, and what either removed goes away.
- **Links:** sub-items, blockers, related tasks and duplicates are shared. Two tasks have one link at most, so a newer one replaces the older one.
- **Refused edits:** a link, parent, type or assignee can stop being possible because of something a teammate did a moment earlier. Foglio undoes that part, sends the rest of your edit, and says so once at the bottom of the team menu.
- **An open task** does not change while you are editing it, except for its pull requests. Syncing continues when you close it.
- **Statuses:** everyone sees the team’s own columns, with the server’s names and order. The last list stays on this Mac for offline work. **Canceled** tasks are closed, but were not completed. If you added a column to a team board in an older version, it goes away once the team’s list has loaded, and its tasks move to the built-in column of the same kind, where teammates already saw them.
- **Changing the columns:** owners and admins can add, rename, color, move and delete columns in the same places as in Personal: the menu of a column, **Manage statuses…** and **Settings → Tasks**. This needs a connection, and nothing is saved for later. Before a column is deleted, Foglio sends your waiting changes and asks where its tasks go. Tasks in the team’s trash count too. The four built-in columns can be renamed but not deleted, and a column keeps its category.
- **Due date:** teammates share the day, so it is the same day in every time zone. A time of day that someone set stays on their Mac.
- **Assignee:** you choose someone from the team. Type to find them, use the arrow keys and press Return. Two people with the same name also show their email, someone without a name has a short code, and someone who left the team is marked until the task is given to another person. The last list of people stays on this Mac for offline work. A name that was typed in an older version stays on that Mac until you choose a person.
- **Created by, Started and Canceled** are below the other fields of a task. The server keeps them, and nobody can edit them.
- **Deleting:** a deleted task goes to **Recently deleted**, in the **•••** menu of Tasks, for everyone in the team. Anyone can restore it with its number, links and history. It stays until someone deletes it for good, which erases it for everyone. The list needs a connection and shows the last 200. **Undo** right after a delete restores the same task. Attached files, its task list and a typed assignee are only on your Mac, so they come back with **Undo** but not from the list.
- **Only on this Mac for now:** attachments, lanes and project logos. Uploaded tasks show teammates the upload date as the created or completed date.

Sync state is in `team-sync.json` inside the team’s folder. Agent access still uses your Personal tasks only.

## How team notes sync

Team notes sync at the same times as tasks. Each note is still a Markdown file on your Mac.

- **Two people edit one note:** changes to the title, folder, linked task and text are kept separately. If both changed the text, the note keeps the first one saved. The other becomes a new note named **(conflict copy)**, with a link in the sidebar.
- **A note with the cursor in it** does not change while you write. A teammate’s changes appear when you click outside it. The sidebar says when some are waiting.
- **Deleting:** a deleted note goes to **Recently deleted** for everyone, and anyone can restore it. Deleting it for good erases it for everyone. If you wrote in a note while a teammate deleted it, your version is kept.
- **Folders:** renaming one renames it for everyone. An empty folder is not shared.
- **Only on this Mac for now:** attached files and the link to a calendar event. Teammates see the name of an attachment without the file.
- **Older notes:** notes that were in a team before this feature stay on your Mac, because Foglio said they would. They show **Only on this Mac**. Share all of them from the sidebar, or one from its options.
- **An empty new note** is sent once it has a title or text. A note deleted before it was ever sent stays in your own trash.

Sync state is in `team-note-sync.json`. `team-notes.json` lists the notes you deleted for good and the ones that are only on your Mac. If that second file is lost, Foglio sends no note until the server shows that it is already shared.

## Pull requests on team tasks

Follow [Connect GitHub on your Mac](connect-github.md) to set up the server, connect an account and choose the team's repositories. After that, a pull request links itself when the task's ID, such as `test-1`, is in its branch name, title or description.

Under **Development** in the task, **Copy branch name** suggests a name if you want one. You can also paste a pull request link there.

The card shows how many pull requests are linked and the state that needs attention most. **Unlink** and **Link** save at once, even if you then cancel the task’s other edits.

## Comments on team tasks

**Comments** is above the history of a team task. A comment uses the same Markdown as notes, and **⌘Return** posts it. It is posted at once, even if you then cancel the task’s other edits.

- **Replies** go under the first comment of a thread. Anyone can **Resolve** a thread, which folds it, or **Reopen** it.
- **Edit and delete:** you can edit your own comments. You can delete your own, and owners and admins can delete any. A deleted comment that has replies keeps its place without its text.
- **While a task is open**, its comments are read again each time the team syncs.
- **Text you have not posted** stays on this Mac when posting fails, when you close the task and when you quit. It is in `comment-drafts.json` in the team’s folder. Trying again never posts it twice.
- **Files** cannot be added to a comment. Attach them to the task.

Comments are not saved for offline reading. Tasks in Personal have none.

## Inbox

**Inbox** in the sidebar shows what teammates did on tasks you follow, in all of your teams, with the number you have not read. It is there in Personal too. You follow a task when you create it, are assigned to it or comment on it. **Follow** and **Unfollow** are beside **Comments** in the task.

- **Opening one** switches to its team, syncs and shows the task. It is then marked as read. With unsaved changes in another task, Foglio asks about those first.
- **Mark as read:** use the check mark, or the options of a row to mark it as unread again. **Mark all as read** leaves out what arrived after the list was loaded.
- **New ones** are loaded every 30 seconds while Foglio is the active app, and when you come back to it. There are no Mac notifications or emails.

## Task history

**History** at the end of a team task shows who created it and what each edit changed, newest first. It is read when you open the task, so close and reopen it to see an edit you just made. Moves within a column and pull request updates are left out. Edits made before the server had this feature are missing, so run `make dev-backend` first.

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
| `make server-check` | Lint the Go server and run all its tests with a throwaway database. |

Read the [backend standards](../server/CONTRIBUTING.md) before changing the Go server. For native UI previews, follow [the screenshot guide](images/README.md). For the landing page, see [website development](../website/README.md).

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
