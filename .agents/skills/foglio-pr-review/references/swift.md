# What good looks like in Foglio's app code

Questions to ask while reading, grouped by score category. They are not a
checklist of things to report. Read the code around the change: these notes can
go out of date, and `head/` is the truth.

## Contents
- design, clarity, swift, state, errors, app, tests

## design

- **Is the behaviour in its owner?** `Store` owns the library and its rules,
  `AppState` owns navigation and preferences, `AgentService` owns what agents can
  do. A view that sorts, filters, validates or saves on its own creates a second
  set of rules, and the connector will not follow it.
- **Does it already exist?** Search `Features/Shared`, `Design` and `Model` first.
- **Can a pure type hold the logic?** `TaskListQuery`, `TaskRelations` and
  `ICSParser` can be tested without a window. Logic inside a `body` cannot.
- **Is the abstraction earned?** A protocol with one conformer, a flag parameter
  that switches between two behaviours, or a helper used once usually costs more
  than it saves.
- **Do dependencies point one way?** `FoglioConnectorKit` must not know about
  `FoglioCore`, and `Model` must not know about `Features`.

## clarity

- Names say what a thing means here. Call sites read as a sentence.
- One level of detail per function. A `body` that needs scrolling should become
  named subviews with their own inputs, not one-line `var`s that share all state.
- Dense one-liners: several statements on a line, nested ternaries, or `$0` in a
  nested closure slow every later reader.
- Comments give a reason or a constraint above the declaration. `AGENTS.md` asks
  for no line-by-line narration. A comment that is no longer true is worse than none.
- No dead code, unused parameters, or leftovers from the approach before.

## swift

- **Is the result right?** Try ordinary input, then empty, repeated, very long and
  non-English input. For text parsing, use phrases people really type.
- **Model states with types.** Enums with associated values beat several optionals
  or booleans that can disagree. Avoid stringly typed identifiers.
- **Optionals:** `guard let` early. Force unwraps need a reason visible nearby.
  Check array indexes that come from an earlier `firstIndex` after a mutation.
- **Value or reference on purpose.** Classes should be `final`. Mark members
  `private` or `private(set)` unless something else uses them.
- **Exhaustive switches** over our own enums, without `default`, so a new case
  stops the build.
- **Codable changes:** a new stored property on a persisted type needs a default
  or an optional, or old libraries fail to decode. This one is often a blocker.
- Prefer the standard library: `reduce(into:)`, `Dictionary(grouping:)`, `lazy`,
  key paths, `localizedStandardCompare` for names people read.

## state

- **Every way in and out.** For a new mode or overlay, list everything that should
  close it: Escape, menu shortcuts, a page change, a workspace switch.
- **The compiler will not catch data races.** `Package.swift` uses Swift 5
  language mode, so isolation is on the reviewer. UI, `Store` and `AppState` work
  belongs on the main actor. Follow a value into each `Task` and callback.
- **After an `await`,** state may have changed. The code must check again before
  it writes, for example when the user switched workspace meanwhile.
- **Lifetimes:** escaping closures, `NSEvent` monitors, notification observers,
  timers and `Task`s stored by a class need `[weak self]` where they would form a
  cycle, and need to be removed or cancelled.
- **One source of truth.** `@State` copied from a parameter goes stale. The models
  are `@Observable`, so do not add `ObservableObject`.
- **Identity:** `ForEach` ids are stable and unique, never an index or `UUID()`
  made in `body`.
- **Cost in `body`:** sorting, parsing, formatters and disk reads run on every
  redraw. Repeated `first(where:)` inside a loop over tasks is quadratic.
- `asyncAfter` or a sleep that waits for layout usually hides an ordering bug.

## errors

- A failed save reaches the user. `Store.write` returns `Bool` and sets
  `persistenceError`; ignoring both means reporting success for lost work.
- `try?` is fine when absence is a normal answer. It is not fine when it turns a
  damaged file into an empty library that is then saved over the original.
- Write the new file before removing the old one, and write atomically.
- Messages say what happened and what to do, without internal details.

## app

- **Data:** keep UUIDs, ticket numbers, status ids, Markdown and old archives
  intact. Timestamps come from `Clock.now()`, which drops fractions of a second so
  that export and import match exactly.
- **Look:** colours, focus, hover and drag feedback come from `Theme`. Check
  whether the PR's own code has size and font tokens or an icon type, and use them.
- **Access:** icon-only controls have an `accessibilityLabel`. Actions are
  `Button`s, not tap gestures, and can be reached with the keyboard. Motion
  respects Reduce Motion.
- **Connector:** if an agent could usefully read or do the new thing,
  `ToolCatalog`, `AgentService` and their documentation change together, arguments
  are checked before anything is changed, and revisions and permissions still
  apply. A purely visual change needs none; the PR should say so.
- **Workspaces:** personal and team libraries never mix. State tied to a workspace
  is cleared in `resetForWorkspace`.
- **Docs:** `README.md`, `connectors/README.md` and `website/` describe only what
  exists. The public site can lag on purpose while a release is paused.

## tests

- The suite is a plain program: `Check.expect` and `Check.equal`, with each suite
  called from `Tests/FoglioTests/main.swift`. **A suite that is not listed there
  never runs.**
- Expect tests for changes to saving, migration, ordering, revisions, permissions
  and validation, including the failure path.
- A good test fails when the behaviour breaks. A test that repeats the
  implementation, or checks a layout constant, adds cost without safety.
- Tests use temporary folders and their own `UserDefaults`, never the real library.
- A bug fix comes with a test that fails without it.
