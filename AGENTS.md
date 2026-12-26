# Working on Foglio

Foglio is a native macOS app with a local MCP connector and a repository-owned
landing page. Keep these surfaces consistent when implementing a change.

## Code comments and validation

- Omit unnecessary comments. When a function needs context, put a short comment
  immediately above its declaration explaining the reason, constraint, or
  non-obvious behavior. Avoid inline and line-by-line narration.
- Treat comments as claims to verify. Read the implementation and its callers,
  validate inputs and edge cases, and run focused tests before relying on a
  comment. Correct stale or misleading comments in code you change.

## Backend code

Read [server/CONTRIBUTING.md](server/CONTRIBUTING.md) before changing `server/` or
`contracts/`. It holds the folder structure, coding rules and review checklist. Run
`make server-check` before handing off.

## Backend pull requests

Use [GitHub Stacks](https://github.com/Priyadharshan0903/Foglio/stacks)
for backend PRs. Start a backend stack from `main` with `gh stack init`,
separate from the UI stack. Use `gh stack add` for each dependent layer.
Keep each layer reviewable and tested against its base. Check the branch
order with `gh stack view` and use `gh stack submit` when authorized to
publish the PRs.

## Commits and pull requests

Do not add AI attribution. Leave out `Co-Authored-By` lines for Claude or other
agents in commit messages, and "Generated with" lines in PR descriptions, even
when a tool adds them by default.

## Change workflow

1. Read the affected app/model code and tests before editing. Preserve library
   data, UUIDs/ticket IDs/status IDs, Markdown, archive compatibility, and user
   preferences. Test with isolated stores, preferences, and calendar fixtures.
2. Put behavior in the owning model/service rather than duplicating it in SwiftUI
   and MCP. Use selected `Theme` tokens for colors, focus, hover, selection, and
   drag feedback. Check light/dark themes, narrow layouts, keyboard access, and
   accessibility for UI changes.
3. **Evaluate connector parity for every feature.** If agents can usefully read or
   perform the behavior, extend an existing tool or add a focused tool in
   `Sources/FoglioConnectorKit/ToolCatalog.swift` and implement it in
   `Sources/FoglioCore/Connectors/AgentService.swift`. Prefer extending the existing
   tool for the same operation. Preserve connection/write permissions, human-draft
   protection, argument validation, optimistic revisions, and persistence errors.
   Validate arguments before mutation. Purely visual changes need no tool; explain
   that decision in the handoff when relevant.
4. **Review documentation and website impact before finishing.** Update relevant
   instructions and feature descriptions in `README.md`, `connectors/README.md`,
   `website/index.html`, and `website/README.md`. Keep connector names, totals,
   read/write labels, descriptions, examples, arguments, and limits synchronized
   across the catalog and these surfaces. Advertise only implemented capabilities.
   Leave unaffected files alone and explain any relevant omission.
5. If screenshots no longer represent the UI, regenerate with native preview
   fixtures and fictional data, never the user's library. Follow
   `docs/images/README.md`; update `website/assets/ASSETS.md` for new/replaced assets.
6. Run relevant checks below and inspect the final diff. Report changes, checks
   passed, and anything unverified. Model tests do not establish that a live drag,
   browser, or agent-host interaction was tested.

## Verification

- App/model/MCP changes: `make test`. The suite is an executable, not `swift test`.
  In restricted runners use `swift build --disable-sandbox --product FoglioMCP`
  followed by `swift run --disable-sandbox FoglioTests`.
- Backend changes: `make server-check`. It needs Docker for a throwaway database and
  never touches the `foglio-team` containers.
- Add meaningful checks for changed persistence, migration, ordering, revisions,
  permissions, and validation. Avoid tests that only mirror layout code.
- Build the app with `./scripts/swiftpm.sh debug build --product Foglio`; set
  `FOGLIO_DISABLE_SWIFT_SANDBOX=1` when required by the runner. Plain `swift build`
  records an old SDK, and macOS then leaves out Liquid Glass.
- `FOGLIO_PAGE_PREVIEWS`, `FOGLIO_TASK_PREVIEWS`, `FOGLIO_SETTINGS_PREVIEWS`, and `FOGLIO_LANDING_ASSETS`
  enable isolated native PNG rendering in `FoglioTests`. Inspect relevant images
  for layout changes; see the screenshot guide for regeneration commands.
- Website changes: `npm --prefix website run build`; check links, assets, tool
  inventory, and download metadata. Preview with `npm --prefix website run dev`
  at `http://127.0.0.1:4173` and inspect desktop/mobile when a browser is available.
  Keep Playwright and its tests removed, as the user requested. Do not add npm
  dependencies for routine static page edits.
- Run `git diff --check`. Preserve unrelated user edits.

## Packaging and handoff

- For requests such as "swap the new DMG" or "update Foglio in Applications", use
  the repository's [foglio-install skill](.agents/skills/foglio-install/SKILL.md).
  `make update-app` builds the release, refreshes website downloads, and installs
  with a backup. Restricted agents can split `make prepare-update` from
  `make install-built` for native filesystem approval. These commands work with
  any agent that has terminal access; no model-specific tools are required.

- Keep website work in this repository unless asked to publish. Do not push,
  publish, or replace an installed app unless authorized by the user.
- When asked for a downloadable release, use `./scripts/dmg.sh release`
  (`FOGLIO_DISABLE_SWIFT_SANDBOX=1` when required by the runner). Verify the app
  signature and DMG checksum, then rebuild the website so generated download
  metadata matches the artifact. Coordinate version changes across the bundle,
  MCP server, documentation, and `website/release.json`.
- When asked to replace the installed app, use `scripts/install.sh` for backup
  and the Applications destination. If mounting is unavailable, use the matching
  verified `build/Foglio.app`. Use native escalation for required filesystem writes.
- After connector schema changes, mention that an agent session may need to restart
  or reconnect. Keep transport and permissions unchanged unless requested.
