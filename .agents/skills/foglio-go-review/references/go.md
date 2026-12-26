# What good looks like in Foglio's server

Questions to ask while reading, grouped by score category. They are not a checklist of
things to report. `head/server/CONTRIBUTING.md` holds the rules; this adds what to look
for. When the two differ, that file is right.

## design

- **Does each layer keep to its job?** Router, handler, service, generated queries. A
  handler with a rule in it, or a service that takes `*http.Request`, cannot be reused by
  a background job.
- **Who owns the data?** A module writes only its own tables and calls another module's
  service for the rest. `platform` never imports a module.
- **Is an interface earned?** Two real implementations, or a circle between modules. It is
  declared where it is used.
- **Does it already exist?** Search `platform`, `testkit` and the other modules first.
- **Is wiring explicit?** No global state, `init()`, or settings read outside start-up.

## clarity

- Names use the product's words and do not repeat the package.
- The normal path stays at the left edge. A function does one thing.
- Comments give a reason or a limit above the declaration, and are still true.
- Documentation, `Makefile`, CI and `sqlc.yaml` still name paths that exist. A check that
  points at an old path can pass without checking anything.

## go

- **Is the result right?** Try ordinary input, then empty, repeated, very long and
  non-English input. Text limits count characters, not bytes.
- **nil:** a nil pointer inside an interface is not nil. A nil slice becomes `null` in JSON.
- **Shadowing:** `err :=` in an inner block can hide the one that is returned.
- **Contexts and timeouts:** the request's own context goes down, `cancel` is called, and
  every call to another service has a limit.
- **HTTP:** bodies are limited and refuse unknown fields, the status matches the table in
  `CONTRIBUTING.md`, and nothing is written after the header. `contracts/openapi.yaml`
  matches. Fields are added, never renamed or removed.

## data

- **Together or not at all:** a change and its history row share a transaction. No call to
  another service happens inside it.
- **Lock order:** GitHub installation, repository, then teams by ID.
- **Read, then write:** can someone else change the row in between? Look for a lock, a
  version check or a constraint.
- **Queries:** values are parameters, columns are named, lists have a bound, and nothing
  runs once per row when one query would do. The generated code matches.
- **Migrations:** a merged file is never edited. `Down` restores what was there. The old
  server keeps working while it runs, and existing rows get a value.
- **Goroutines:** each one has an end, and shared data has an owner or a lock.

## security

- **Access:** the caller comes from the token. Each route checks membership of the
  organization or team it touches, and an outsider is tested. Wrong here is a blocker.
- **Secrets:** only hashes are stored. Signatures are compared in constant time.
  Nothing secret is in a URL that is logged, in an error, or in a test fixture.
- **Untrusted text** from GitHub, tokens and people is checked before it is saved or shown.
  A redirect goes only to an address the server built.

## errors

- Handled once: logged or returned, not both, and never dropped.
- Compared with `errors.Is` or `errors.As`. "Not found" is told apart from "the database is
  down".
- The person learns what to do next. The log learns the cause, but no titles, notes,
  emails or tokens. Library errors can quote what people wrote.

## tests

- They go through the API against a real PostgreSQL. Fakes stand only for things outside
  our control.
- They cover the refusal, the outsider, the repeated `Idempotency-Key`, and two people at
  once where order matters.
- A good test fails when the behaviour breaks. Change the code under test and see.
- No sleeping, no order between tests, no shared state.
