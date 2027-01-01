# Team workspaces

**Connected means the server is reachable.** The development API stores organizations, teams, roles, invitations, team tasks and team notes in PostgreSQL. Two people on a team see the same tasks and notes.

Start with the [local setup guide](local-development.md). For the next shared-board demo, two teammates should be able to open the same board, edit offline, reconnect and see the same cards, order and ticket IDs. That work belongs to [#18](https://github.com/Priyadharshan0903/Foglio/issues/18). Sign-in and membership controls are prerequisites for testing with real users.

## What to pick up next

- **Backend** — Finish the hosting checks: backups and a test with two Macs (#122). The Mac app already uses the [task and note API](../server/README.md#team-tasks-and-changes) (#18, #20).
- **Desktop handoff** — The sign-in pages, account settings and member list are in Foglio Dev and work with real accounts on the hosted server. Check them with a second person.
- **Next collaboration test** — Check membership revocation with two signed-in accounts, then exercise offline edits and reconnection before adding live updates (#19).

## How we track progress

[GitHub Issues](https://github.com/Priyadharshan0903/Foglio/issues) holds the acceptance criteria. This table describes what contributors can test on this branch. Link changes and test evidence to the relevant issue, update the corresponding row when behavior changes, and close the issue after checking its acceptance criteria. A local check leaves hosted and multi-device checks open.

| Issue | Available on this branch | Next check or implementation |
| --- | --- | --- |
| [#13 · M0 · App navigation](https://github.com/Priyadharshan0903/Foglio/issues/13) | Notes, Tasks, Calendar and Settings. Recently deleted lives in Notes. The Mac minimizes to the Dock. | Review the simplified navigation with an existing library and archive. The product decision to remove the floating bar and its pop-ups supersedes the original issue text. |
| [#14 · M1 · Backend](https://github.com/Priyadharshan0903/Foglio/issues/14) | Go API, PostgreSQL, local Compose stack, readiness check and backend CI. | Done. Hosting continues in [#122](https://github.com/Priyadharshan0903/Foglio/issues/122), and the [AWS configuration](../infra/README.md) stays paused. |
| [#15 · M2 · BizAuth](https://github.com/Priyadharshan0903/Foglio/issues/15) | People sign in to Foglio Dev through the browser on the hosted server. Local development still uses an identity in Keychain. | Done. |
| [#16 · M3 · Organizations](https://github.com/Priyadharshan0903/Foglio/issues/16) | Create organizations and teams, and switch workspaces. Settings → Organizations lists members, changes roles and removes people. It also renames organizations and teams, lets people leave them, hands an organization to a new owner and changes who is on a team. The API records organization membership changes. | Verify revocation with two signed-in accounts. Deleting organizations and teams is next in [#206](https://github.com/Priyadharshan0903/Foglio/issues/206). |
| [#17 · M4 · Invitations](https://github.com/Priyadharshan0903/Foglio/issues/17) | A single-use team code expires after seven days. | Implement email, deep links, revocation, resend and rate limits. Test expired and reused invitations. |
| [#18 · M5 · Task sync](https://github.com/Priyadharshan0903/Foglio/issues/18) | The API stores team tasks with ticket numbers, versions and a change feed. Foglio Dev syncs them with the team’s own columns, which owners and admins can edit, and assignees, sends offline changes later, shows each task’s comments and history, and restores deleted tasks. An inbox covers all of a person’s teams. | Add the SQLite cache. Verify convergence on two Macs. |
| [#19 · M6 · Live updates](https://github.com/Priyadharshan0903/Foglio/issues/19) | Pending | Deliver ordered team changes and presence over WebSockets. Test reconnection and missing changes after sleep. |
| [#20 · M7 · Team notes](https://github.com/Priyadharshan0903/Foglio/issues/20) | Foglio Dev syncs team notes, including folders and the trash, and keeps both versions of a conflicting edit. | Verify convergence on two Macs. Share empty folders and attachments. Create meeting notes in a team from Calendar. |
| [#21 · M8 · Pull requests](https://github.com/Priyadharshan0903/Foglio/issues/21) | Foglio Dev shows linked pull requests on cards and in a task’s Development section. Owners connect GitHub in Settings → Integrations, and owners and admins turn on repositories for each team. | GitHub is connected to the hosted server. Follow [the setup guide](connect-github.md) with two people and verify PR linking, repeated deliveries and merge updates. |
| [#22 · M9 · Mail delivery](https://github.com/Priyadharshan0903/Foglio/issues/22) | Pending | Configure a sending domain, verify delivery and handle bounces and complaints. |
| [#23 · M10 · Release review](https://github.com/Priyadharshan0903/Foglio/issues/23) | Agent access remains limited to Personal. | Review permissions, rate limits and logs. Test backup restoration, monitoring and opt-in team agent access. Update release documentation. |
| [#122 · Hosting](https://github.com/Priyadharshan0903/Foglio/issues/122) | The server runs on Railway over HTTPS with real sign-in, and Foglio Dev can connect to it. | Keep the server and its database in the same region, because saving a task takes several queries and stops after five seconds. Turn on backups and restore one, and check that two Macs see each other’s changes. The [hosting guide](deploy-server.md) has the steps. |

## Desktop review checklist

Use fictional content in Foglio Dev. The [native preview guide](images/README.md) covers reproducible layout checks. Run `make test` and `make dev-test` for behavior and persistence. Before inviting testers, record the macOS version, theme and window size for each manual pass.

- [ ] Check the four default columns at 1280 points. Add another status, resize the window, drag a card across the scroll boundary, and cancel a second drag.
- [ ] Create a task with a project, labels, parent and blocker. Use arrows, Return and Escape in the menus. Check that cancelling a menu leaves the draft intact. Save and reopen it.
- [ ] In a note and a task description, type `/`, find Code block, change the language, copy the code, exit to prose and undo. Compare the saved Markdown with the original snippet.
- [ ] Repeat in light and dark themes, with keyboard-only navigation, VoiceOver and Reduce Motion.
