# README screenshots

These are native SwiftUI snapshots from the opt-in test preview renderers. They use fictional notes and tasks, temporary libraries, and isolated preferences. The agent connection state is an example; no agent server is started by that preview.

`FOGLIO_TASK_PREVIEWS` also emits `drag-feedback-<theme>.png` for all fourteen palettes. These render the actual lane highlight, insertion line, and full-height placeholder with simulated hover state and fictional cards. `native-lift-ember.png` renders the real board after a simulated native source-lift callback; it checks the source gap and restoration lifecycle. `native-drag-card-ember.png` renders its actual lifted-card image, including shadow padding. These are not live mouse drag verification. The existing board screenshots show the normal resting state.

| Image | Renderer | Content |
| --- | --- | --- |
| `tasks-board.png` | `Tests/FoglioTests/TaskPreviews.swift` | Ember board with ticket IDs, a custom In review status, priorities, projects, labels, estimates, subtasks, and blockers. |
| `notes-editor.png` | `Tests/FoglioTests/LandingAssets.swift` | Notes editor with a fictional studio-launch checklist. |
| `task-editor.png` | `Tests/FoglioTests/LandingAssets.swift` | Shared rich editor with task properties and a saved ticket ID. |
| `agent-connections.png` | `Tests/FoglioTests/SettingsPreviews.swift` | Agent settings with access switches and setup buttons. |

`FOGLIO_TASK_PREVIEWS` also emits `completion-<theme>.png` in all fourteen palettes to inspect wrapped/truncated strikes, plus narrow board and list renders in Ember and Harbor. `completion-board-*` and `completion-list-*` capture open, moving, completed, and reopened states of a model-driven status change in a mounted native view. These timed snapshots check the strike reveal across status groups; they do not exercise a live mouse drag or toggle the system Reduce Motion preference. The published board screenshot shows the resting strikethrough.

For desktop review, inspect `board-empty.png` at 1280 points and `board-compact.png` at 740 points. The `new-*`, `code-*` and `dropdown-*` previews show task creation, a numbered code block and menu content in Light and Dark Monochrome. Exercise popover positioning and keyboard focus separately in the app.

Regenerate the source previews from the repository root.

```sh
FOGLIO_LANDING_ASSETS=/tmp/foglio-documentation-landing \
FOGLIO_TASK_PREVIEWS=/tmp/foglio-documentation-tasks \
FOGLIO_SETTINGS_PREVIEWS=/tmp/foglio-documentation-settings \
swift run --disable-sandbox FoglioTests
```

Inspect `deleted-light.png` and `deleted-dark.png` in the landing output for the minimum window size. Copy the curated renders into their README and website locations.

```sh
cp /tmp/foglio-documentation-landing/notes-*.png website/assets/originals/app/
cp /tmp/foglio-documentation-landing/editor-ember.png website/assets/originals/app/
cp /tmp/foglio-documentation-tasks/board-ember.png website/assets/originals/app/tasks-ember.png
cp /tmp/foglio-documentation-settings/agents-ember.png website/assets/originals/app/connectors-ember.png
cp website/assets/originals/app/tasks-ember.png docs/images/tasks-board.png
cp website/assets/originals/app/notes-ember.png docs/images/notes-editor.png
cp website/assets/originals/app/editor-ember.png docs/images/task-editor.png
cp website/assets/originals/app/connectors-ember.png docs/images/agent-connections.png
```

For the website, convert each source PNG to its matching `website/assets/images/*.webp` with `cwebp -q 92`. Preserve aspect ratios and keep descriptive alt text. The PNGs here are committed so GitHub can display the README without relying on attachment URLs or a running website.

## Local development guide

Render the development-only welcome and organization screens with fictional organizations and an in-memory membership service. Inspect both light and dark variants before updating the guide.

```sh
FOGLIO_SETTINGS_PREVIEWS="$PWD/.build/workspace-previews" make dev-test
cp .build/workspace-previews/welcome-dark.png docs/images/dev-welcome.png
cp .build/workspace-previews/memberships-light.png docs/images/dev-organizations.png
```
