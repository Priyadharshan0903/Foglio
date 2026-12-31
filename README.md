# Foglio

A native Mac workspace for notes, tasks, and your calendar—with a local MCP connector for your agents.

Write in a familiar editor, organize tasks on a board, list or timeline, and turn meetings into notes and follow-ups. Choose a theme and accent color; your notes stay in Markdown and your task data stays on your Mac.

![Foglio task board in the Dark theme, with a sidebar of projects, status lanes, stories and their sub-items, due dates and priorities](docs/images/tasks-board.png)

*Actual app renders from the test preview fixtures. All notes, tasks, and connection states shown here are examples.*

## A closer look

<table>
<tr><th>Today</th><th>Task details</th></tr>
<tr>
<td><img src="docs/images/today.png" alt="Today as one timeline: earlier meetings, the current time, the next meeting, tasks that need attention and what is coming up" width="720"></td>
<td><img src="docs/images/task-editor.png" alt="A story open over the board, with its description and sub-items beside its properties" width="720"></td>
</tr>
<tr><th>Notes</th><th>Calendar</th></tr>
<tr>
<td><img src="docs/images/notes-editor.png" alt="Notes with folders, a list by date and a note with a checklist" width="720"></td>
<td><img src="docs/images/calendar.png" alt="A week of meetings from three calendars, each with its own color" width="720"></td>
</tr>
</table>

- **Today:** the day as one timeline: meetings that are over, a line at the current time, the meeting under way or next, tasks that are overdue, due today or in progress, the rest of the day and what is due soon. Recent notes sit under the title.
- **Notes:** rich text, headings, highlights, nested numbered and unordered lists, circular checklists, quotes, code, tables, links, and attachments. Paste from a web page and the formatting stays; paste or drop images and files straight into a note. Markdown files remain readable outside Foglio.
- **Tasks:** board, list and timeline views, drag between or within status columns with saved manual ordering, custom statuses, stable `FOG-42` ticket IDs, story, task, and bug types with subtasks and sub-bugs, priorities, projects, assignees, labels, due dates, estimates, and blocking relationships.
- **Calendar:** day, week and month views of macOS Calendar, a calendar URL, or an `.ics` file. Create a meeting note or a follow-up task without leaving the workspace.
- **Make it yours:** four themes with nine accent colors or your own, custom colors, corners and spacing, your own fonts and text sizes, a themed date picker, quick capture, a customizable global New Note shortcut, and focused Settings pages.
- **Take your work with you:** export readable Markdown and a restorable archive with attachments. Import asks before replacing your library.

Folders are filters above the notes, which are listed by when you last edited them; drop a note on a folder pill to move it. **•••** has **Select notes…**, to move or delete several at once, **Show folders** (which gives folders their own column), and **Recently deleted**, where a note can be restored for 10 days. Older libraries and archives still load. Foglio ignores retired activity logs and goals and leaves their original files untouched. New exports omit those sections.

## Get started

**Contributing?** Follow the [local setup guide](docs/local-development.md) for prerequisites, onboarding, team invites, tests and troubleshooting.

For a local test on a Mac with Swift, Go 1.26+ and Docker Desktop running, run `make dev` from the repo root. It starts PostgreSQL and the Go API, checks [readiness](http://127.0.0.1:8788/healthz), then opens **Foglio Dev**. Use `make dev-app` to try notes and tasks without Docker. The development build keeps its own preferences, local agent socket and library in `~/Library/Application Support/Foglio Dev/`. Your test notes and tasks stay there across restarts. Only those in a team are sent to the team API.

Use `make dev-backend` to start just the backend and `make dev-stop` to stop its containers while keeping the database. Quit Foglio Dev with **⌘Q**. The installed app is untouched.

The current preview targets **Apple silicon Macs with macOS 14 or later**. Build locally with Swift 6 and the macOS SDK:

```sh
make dmg
./scripts/install.sh build/Foglio.app
```

The DMG is written to `build/Foglio-0.5.0.dmg`. The installer replaces `~/Applications/Foglio.app` and keeps the previous app as a backup. This is a locally signed preview, rather than a notarized public release.

To build, refresh the local website preview, and replace your installed copy in one command, run `make update-app`. Agents can follow the portable [foglio-install skill](.agents/skills/foglio-install/SKILL.md), also linked in `AGENTS.md`. Its canonical source lives in `.agents/skills`; `.claude/skills` links the same skill for Claude Code. Other agents can read that file or run the Make command directly, regardless of model.

For development, use `make build`, `make app`, or `make test`. The tests run as the `FoglioTests` executable; see [Package.swift](Package.swift) for the Command Line Tools testing limitation.

The [public landing page](https://priyadharshan0903.github.io/Foglio/) stays on the published **0.5.0** download. Development builds and screenshots stay separate. To preview the [website](website/README.md) locally with your own DMG, run the following commands.

```sh
npm --prefix website run build
npm --prefix website run dev
```

Open **http://127.0.0.1:4173** and keep the server running. The site has no npm dependencies.

## Team backend development

The [team roadmap](docs/roadmap.md) links each GitHub issue to its local implementation, remaining work and acceptance checks.

Run `make dev` for team onboarding. In **Settings → Organizations**, create an organization and its first team or join with a code. Owners and admins can rename organizations and teams there and choose who is on a team, and anyone can leave one. Use `make dev-invite` to get a local demo code. The sidebar shows the active team and organization. **Connected** means the local server is reachable. Team tasks and notes are shared through that server and also kept on this Mac, so you can work offline. Comments on team tasks need a connection. Files you attach stay on your Mac, and nothing in Personal is sent.

To see pull requests on team tasks, follow [Connect GitHub on your Mac](docs/connect-github.md).

The [Go service](server/README.md) stores organizations, teams, roles, membership history and invitations in PostgreSQL. See the [database diagram](docs/database-schema.md) or run `make dev-db` to [browse the local database](docs/local-development.md#browse-postgresql). Foglio Dev uses a device credential in Keychain. Personal works without an account or server. See the [HTTP contract](contracts/openapi.yaml). The [AWS configuration](infra/README.md) is disabled.

## Editor and task controls

In Notes or a task description, type `/` at the start of a line to search for a command. Select text and press **⇧⌘\** to wrap it in a code block. Place the caret inside a block to change its Markdown language, copy the code without the fences, or return to prose with **Exit code**. Line numbers appear only in the editor.

Open a task to search for an assignee, project, parent or blocker. You can enter new names and select several labels or blockers. Assignee suggestions come from existing task text in the current library. Use **⇧⌘Return** to save.

Each project shows an avatar made from its name. To use a logo instead, right-click the project in the sidebar, or click the avatar on the project's page, and choose **Add Logo…**. Foglio keeps a small copy with your library, and exports include it.

## Themes and shortcuts

**⌘M** minimizes Foglio to the Dock. Click Foglio in the Dock to restore a minimized or closed window. **⇧⌘Space** opens Quick notes in the main window and **⇧⌘T** opens Tasks.

**⌘K** (or **Search…** at the top of the sidebar) searches tasks, notes, pages and commands, ignoring case and accents. Type something new to draft a task; a date or priority at the end, such as "Send the proofs by Friday, urgent", is filled in for you to review. **⌘1** to **⌘4** open Today, Tasks, Notes and Calendar, and **⌘F** filters the current page. While you are writing a note, **⌘K** inserts a link, **⌘F** finds text in that note and **⇧⌘F** opens search.

Drag the edge of the sidebar to resize it, and press **⌃⌘S** to hide or show it. Foglio remembers both. Double-clicking the top of the window follows your macOS setting for title bars.

Choose **Settings → Appearance** to pick a theme (Light, Paper, Dark or Midnight) and, separately, one of nine accent colors. The accent is used for main actions, links and the current date. Themes chosen in earlier versions open as the closest new theme and accent.

The same page also lets you use any accent color, change the background, sidebar, card, text and status colors of each theme, and adjust corners, spacing, line strength, status tint, transparency, shadows and animations. On macOS 26 and later, the sidebar, page headers, buttons and panels are Liquid Glass; **Glass** sets it from frosted to clear, and turning off **Transparency** makes every surface solid. Foglio warns you when text becomes hard to read, and **Restore default style** undoes all of it.

Choose **Settings → Fonts & text** to change the app font, the font of notes and the code font to any font installed on your Mac, and to set text sizes, line spacing and how wide the text of a note may get. Buttons and icons grow with the text. Your Markdown files are not changed.

In **Settings → Shortcuts**, click the New Note shortcut and press a new combination. Letters, numbers, punctuation, function keys, and navigation keys work with Command, Control, or Option, optionally adding Shift. The recorder uses your keyboard's actual key codes and labels. Escape cancels; the arrow beside a changed shortcut restores ⇧⌘N. The page also lists the other shortcuts. Changes apply immediately and survive restarts. Foglio reports unavailable combinations and keeps the previous shortcut if registration fails. macOS may reserve some keys for system actions. The in-app **⌘N** menu command remains available.

## Calendar

**Day**, **Week** and **Month** show your meetings, with one color for each calendar. The arrows move by a day, week or month, **Today** returns to the current time, and the date button goes to any date. Meetings that overlap are shown side by side, and one that runs past midnight continues on the next day. In a month, click a day's number to open that day.

Click a meeting for its details in a panel at the right edge (drag its edge to resize it), to join it, or to start a note or a follow-up task from it; these are also in its context menu. Today shows the same meetings in its timeline, where the next one can be joined from its row. **•••** has **Refresh** and **Calendar source…**, where you choose macOS Calendar, a calendar URL, or an `.ics` file. Foglio says so when a source cannot be read or an export is out of date. It does not show all-day events or create meetings.

## Connect your agents

Foglio ships **FoglioMCP**, a local **MCP stdio server** for **Codex, Claude Code, and Claude Desktop**. Agents can read and organize your personal workspace through **26 tools**. Requests go to the running app, so updates appear in its live store and editor data.

![Foglio’s Agent connections settings with access controls and setup buttons for Codex and Claude](docs/images/agent-connections.png)

1. Open **Settings → Agent connections** and enable **Allow connections**. Access starts with reading only.
2. Copy the setup for your agent. Use the command in Terminal for Codex or Claude Code, or add the JSON configuration to Claude Desktop’s MCP settings.
3. Keep Foglio open, and start a new agent session or reconnect so it discovers the tools.
4. Enable **Allow changes** when you want agents to create or update content.

While connections are allowed, the sidebar shows **Agents can connect** above Settings, or a warning when they cannot. Click it to open these settings.

For an app installed in your personal Applications folder:

```sh
# Codex
codex mcp add foglio -- "$HOME/Applications/Foglio.app/Contents/MacOS/FoglioMCP"

# Claude Code
claude mcp add --transport stdio --scope user foglio -- "$HOME/Applications/Foglio.app/Contents/MacOS/FoglioMCP"
```

The helper uses a private Unix socket. No HTTP server, hosted bridge, API key, or npm package is needed. Access switches apply to all connected local agents; each agent may still send workspace content to its model provider according to that agent’s configuration.

### What you can ask

- “Create a launch checklist in my Studio notes folder.”
- “Add an In review status and move FOG-42 there.”
- “Show high-priority tasks for the Studio launch project.”
- “Read tomorrow’s meetings and create notes and follow-up tasks for the design review.”

### All 26 connector tools

Read tools work with connection access enabled. Write tools also require **Allow changes**.

| Tool | What it does | Access |
| --- | --- | --- |
| `foglio_status` | Check the connection, permissions, and calendar source. | Read |
| `task_statuses` | List ordered statuses, stable IDs, and workspace revisions. | Read |
| `task_status_create` | Add a custom board status within a workflow category. | Write |
| `task_status_update` | Rename or reorder a status while keeping its ID. | Write |
| `task_lists` | List task lists, independently of board statuses. | Read |
| `task_list_create` | Create a task list. | Write |
| `tasks_list` | Search tasks in saved manual order and filter by list, status, project, or priority. | Read |
| `task_get` | Read a task and its revision by UUID or ticket ID. | Read |
| `task_create` | Create a task with its description and properties. | Write |
| `task_update` | Edit task content, properties, or relationships. | Write |
| `task_move` | Move a task between lists/statuses or place it before/after another card. | Write |
| `note_folders` | List note folders and their note counts. | Read |
| `note_folder_create` | Create a note folder. | Write |
| `notes_list` | Search notes by title or content, with summaries. | Read |
| `note_get` | Read a note’s full Markdown and current revision. | Read |
| `note_create` | Create a Markdown note in a folder. | Write |
| `note_update` | Update a note’s title or full Markdown body. | Write |
| `note_move` | Move a note to another folder. | Write |
| `calendar_list` | List calendar sources and their editing capabilities. | Read |
| `calendar_events` | Read events within a date range, up to 92 days. | Read |
| `calendar_event_get` | Read an event and its current revision. | Read |
| `calendar_event_create` | Create a personal timed event in a writable macOS calendar. | Write |
| `calendar_event_update` | Edit an eligible personal event. | Write |
| `calendar_event_move` | Reschedule an event or move it to a writable calendar. | Write |
| `meeting_note_create` | Create a note linked to a meeting. | Write |
| `meeting_task_create` | Create a follow-up task from a meeting. | Write |

### Task properties and editing behavior

Task creation and updates accept a Markdown description, list, status, priority, project, assignee, labels, due date, estimate, parent task, and blocking tasks. Assignees are local text labels; they do not create accounts or send notifications. Use `task_statuses` to discover custom status IDs. Ticket IDs stay stable when titles or statuses change.

Read an item before editing and pass its current `revision`. Stale edits return `conflict`; task edits return `resource_busy` while that task’s editor is open. Status renames and reordering use the workspace revision returned by `task_statuses`. Notes and task descriptions support the editor’s Markdown formats; the tools update content directly rather than simulating typing.

Lift a task card to drag a full-size preview with a shadow. A theme-colored placeholder reserves its destination while nearby cards move to make room; the lane highlight and insertion line show where it will land. Hold the card near a lane's top or bottom to scroll through a longer column, or near the board's left or right edge to reach other lanes. Scrolling speeds up toward the edge and stops when you move away or end the drag. Dropping saves the move; cancelling restores the original layout without changing stored order.

Ordering survives restarts and archive export/import; new tasks appear first. Board and list share **Manual order**. The row under the views searches tasks and filters them by person, story, type and priority; choose several of each. **More** has status, project, list and sorting. **Clear** removes everything. **Group by** splits the board into rows by assignee, story or priority; dropping a card in another row gives it that value. Choosing a date/priority sort is still available; dragging or using **Move up / Move down** switches back to Manual order. Filtered views move only the chosen task and preserve the other tasks' relative order.

A card shows its key, estimate and priority above its title, followed by its story, labels, due date, project and assignee. A blocked card has an amber edge stripe and a **Blocked** pill. The **+** after the last lane adds a status. To delete one you added, use **•••** on its lane and choose where its tasks go. The four built-in statuses can only be renamed. The list groups tasks by status, and a group can be collapsed. A task opens in a side panel over the right edge of the window, so the board keeps its full width, with its properties below the title. Drag its left edge to make it wider; double-click the edge for the usual width. The rest of the page stays usable: click another card to switch, and unsaved changes ask first. A long description is folded under a fade; **Show more** opens it in full. **Settings → Tasks** (or **•••** in the panel) opens tasks in a dialog instead, with the properties in a column on the right. **New task** opens the same way.

A story can be split into **subtasks** and **sub-bugs**. They are listed in a table inside the story, where the type, status and title can be changed in place and the key opens the item. A bug has no sub-items. A sub-item shows its story on the board and at the top of its own editor, where a click goes back to it. Any two tasks can be linked: **Link item** records that one blocks, relates to or duplicates the other, and the link shows on both. **Attach**, or a file dropped on the editor, keeps a copy of the file with the item. Click it for Quick Look.

The timeline shows each task from the day it was created to its due date, grouped by project. Open work that is long overdue stays at the left edge, and tasks without a due date are counted below the chart.

Completed task titles stay struck through in board and list views. Moving a task to Done (including custom Done-category statuses) draws the strike from left to right; reopening removes it. Reduce Motion shows the completed style immediately. The same feedback applies when an agent completes a task through the existing connector tools.

Agents can use `task_move` with one of `before_id` / `after_id` (UUID or ticket ID) and a fresh `order_revision` from `tasks_list` or `task_get`, alongside the task's content `revision`. The anchor must be in the destination status; optionally supply `status` to move across columns while positioning. Intervening reorders, additions, deletions, or status/list changes return `conflict`. See the [connector ordering example](connectors/README.md#rearrange-tasks).

Repository contributors and agents should follow [AGENTS.md](AGENTS.md) for app, connector, documentation, website, screenshot, validation, and release follow-ups.

Calendar reading works with the selected source. Calendar writes require existing full macOS Calendar access and a writable calendar. The connector edits personal, non-recurring timed events; invited meetings and all-day events are outside its editing support. Calendar URLs and `.ics` files support reading, meeting notes, and follow-up tasks.

There are no delete, arbitrary-file, or shell-execution tools. See the [connector guide](connectors/README.md) for configuration, parameters, permissions, examples, and troubleshooting.

## Screenshots and verification

The images above come from the native test renderers, using temporary libraries and isolated preferences. They contain no personal notes or tasks. [Screenshot provenance and regeneration](docs/images/README.md) explains how to update them. The optional renderers run alongside the app and connector tests.
