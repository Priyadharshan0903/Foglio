# README screenshots

These are native SwiftUI snapshots from the opt-in test preview renderers. They use fictional notes and tasks, temporary libraries, and isolated preferences. The agent connection state is an example; no agent server is started by that preview.

`FOGLIO_TASK_PREVIEWS` also emits `drag-feedback-<theme>.png` for every theme. These render the actual lane highlight, insertion line, and full-height placeholder with simulated hover state and fictional cards. `native-lift-dark.png` renders the real board after a simulated native source-lift callback; it checks the source gap and restoration lifecycle. `native-drag-card-dark.png` renders its actual lifted-card image, including shadow padding. These are not live mouse drag verification. The existing board screenshots show the normal resting state.

| Image | Renderer | Content |
| --- | --- | --- |
| `tasks-board.png` | `Tests/FoglioTests/PagePreviews.swift` | Dark board from the sample library, with stories, sub-items, a custom In review status, due dates and priorities. |
| `today.png` | `Tests/FoglioTests/PagePreviews.swift` | Today's timeline with example meetings, tasks and recent notes. |
| `task-editor.png` | `Tests/FoglioTests/PagePreviews.swift` | A story from the sample library in the side panel beside the board, with its properties under the title. |
| `notes-editor.png` | `Tests/FoglioTests/PagePreviews.swift` | Folders, the note list and a note with a checklist. |
| `calendar.png` | `Tests/FoglioTests/PagePreviews.swift` | A week from three example calendars. |
| `agent-connections.png` | `Tests/FoglioTests/SettingsPreviews.swift` | Agent settings with access switches and setup buttons. |

`FOGLIO_TASK_PREVIEWS` also emits `completion-<theme>.png` in every theme to inspect wrapped/truncated strikes, plus narrow board and list renders in Dark and Light. `completion-board-*` and `completion-list-*` capture open, moving, completed, and reopened states of a model-driven status change in a mounted native view. These timed snapshots check the strike reveal across status groups; they do not exercise a live mouse drag or toggle the system Reduce Motion preference. The published board screenshot shows the resting strikethrough.

For desktop review, inspect `board-empty.png` at 1280 points and `board-compact.png` at 740 points. The `new-*`, `code-*` and `dropdown-*` previews show task creation, a numbered code block and menu content in Light and Dark. Exercise popover positioning and keyboard focus separately in the app.

## Regenerate

macOS draws glass in the window server, so these images need `FOGLIO_PAGE_PREVIEW_LIVE`. It shows each window briefly and reads back only that window. `FOGLIO_PREVIEWS_ONLY` leaves out the checks, and `FOGLIO_PAGE_PREVIEW_ONLY` takes the first letters of image names, separated by commas. Run from the repository root on macOS 26 or later.

```sh
export FOGLIO_PREVIEWS_ONLY=1 FOGLIO_PAGE_PREVIEW_LIVE=1
FOGLIO_PAGE_PREVIEWS=/tmp/foglio-pages FOGLIO_PAGE_PREVIEW_ONLY=sample-board,sample-story,today-light,notes-light,calendar-light \
FOGLIO_SETTINGS_PREVIEWS=/tmp/foglio-settings ./scripts/swiftpm.sh debug run FoglioTests

copy() { sips -Z 1680 "$1" --out "docs/images/$2"; }
copy /tmp/foglio-pages/sample-board-dark.png tasks-board.png
copy /tmp/foglio-pages/today-light.png today.png
copy /tmp/foglio-pages/sample-story-light.png task-editor.png
copy /tmp/foglio-pages/notes-light.png notes-editor.png
copy /tmp/foglio-pages/calendar-light.png calendar.png
copy /tmp/foglio-settings/agents-dark.png agent-connections.png
```

`FOGLIO_PAGE_PREVIEW_SCROLL=150` also scrolls each page, to check what shows behind the page headers.

Keep the [public website](../../website/README.md) on the 0.5.0 screenshots until the next public release.

For a future website release, convert each approved source PNG to its matching `website/assets/images/*.webp` with `cwebp -q 92`. Preserve aspect ratios and keep descriptive alt text. The PNGs here are committed so GitHub can display the README without relying on attachment URLs or a running website.

## Local development guide

Render the development-only welcome and organization screens with fictional organizations and an in-memory membership service. Inspect both light and dark variants before updating the guide. Welcome shows the app icon from `build/Foglio.icns`, so make it first; without it the image shows a generic icon.

```sh
swift scripts/make-icon.swift
FOGLIO_PREVIEWS_ONLY=1 FOGLIO_PAGE_PREVIEW_LIVE=1 FOGLIO_SETTINGS_PREVIEWS=/tmp/foglio-workspace \
./scripts/swiftpm.sh dev run FoglioTests
sips -Z 1680 /tmp/foglio-workspace/welcome-light.png --out docs/images/dev-welcome.png
sips -Z 1680 /tmp/foglio-workspace/memberships-light.png --out docs/images/dev-organizations.png
```
