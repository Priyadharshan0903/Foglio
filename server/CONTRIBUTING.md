# Working on the backend

How the Go server is organized and how we write code for it. It applies to people and to coding agents. If a rule gets in your way, change it here in a pull request, so it changes for everyone.

- [Before you open a pull request](#before-you-open-a-pull-request)
- [Folders](#folders)
- [How a request moves through the code](#how-a-request-moves-through-the-code)
- [Go code](#go-code)
- [Database](#database)
- [HTTP API](#http-api)
- [Security](#security)
- [Tests](#tests)
- [Pull requests](#pull-requests)

## Before you open a pull request

Set up your Mac with the [local development guide](../docs/local-development.md). Then, from the repository root:

| Command | Use |
| --- | --- |
| `make server-check` | Everything below that checks code. This must pass. |
| `make server-test` | Every test with the race detector, on a throwaway PostgreSQL in Docker. |
| `make server-test ARGS="-run TestNotes ./internal/modules/notes"` | One test. |
| `make server-lint` | Formatting, common bugs and import rules. |
| `make server-format` | Fix formatting and imports. |

The first run downloads the linter into `.build/tools`. CI uses the same version and also checks that the generated query code is up to date.

## Folders

Code is grouped by module. A module is one thing Foglio does, such as notes or tasks.

```
server/
  cmd/
    foglio/              starts the server and connects the modules
    github-app/          registers a GitHub App for a contributor
  internal/
    modules/             what Foglio does
      orgs/              people, organizations, teams, members, invites
      tasks/             tasks, statuses, relations, history
      notes/
      github/            webhooks, connecting, pull request links
    platform/            shared code that knows nothing about the modules
      config/            all settings, read once at start-up
      httpapi/           router, sign-in check, request log, errors, JSON helpers
      logging/           the logger, and what an error may show in it
      signin/            checks access tokens
      changefeed/        team lock, retries, change numbers
      githubapp/         calls GitHub's API
      webpage/           pages shown in a browser
      database/          migrations, queries, generated code
    testkit/             shared test helpers
```

Copy the shape of [`notes`](internal/modules/notes), the smallest module. `platform/config` does not exist yet, so `cmd/foglio` still reads the settings. Do not move old code in the same pull request as a feature.

Inside a module:

| File | Holds |
| --- | --- |
| `routes.go` | Its URLs |
| `handler.go` | Reads the request and writes the response |
| `service.go` | Rules, permissions and the transaction |
| `types.go` | Request and response shapes |
| `notes_test.go` | Tests |

A small module can use fewer files. Split a large one by topic, such as `service_members.go` or `handler_webhook.go`. Do not add packages named `utils`, `common`, `helpers` or `models`.

**Rules between modules**

1. `platform` never imports a module.
2. A module writes only to its own tables. To change another module's data, call that module's service.
3. Modules never import each other in a circle. When both need each other, one declares a small interface for what it needs and `cmd/foglio` passes in the other. For example, a new task has to be linked to pull requests that already mention it. `github` imports `tasks`, so `tasks` declares the [`PullRequests`](internal/modules/tasks/types.go) interface.
4. There is one `go.mod`, and one shared list of migrations, because the tables refer to each other.

The linter checks rule 1, and Go refuses circular imports. Rule 2 is checked in review.

## How a request moves through the code

**router → handler → service → generated queries**

- The **router** checks who is calling, limits the body, and turns the result or error into an answer.
- The **handler** knows about HTTP. It reads and checks the shape of the input, calls the service once, and writes the answer. It has no rules and no SQL.
- The **service** knows about Foglio. It checks permissions, applies the rules and owns the transaction. It takes a `context.Context` and plain values, and never an `*http.Request`, so a background job can use it too. For an edit, it takes a function that changes the saved fields, so those that were not sent keep the latest value.
- The **queries** come from sqlc. Do not wrap them in a repository layer or an interface.

## Go code

Follow [Effective Go](https://go.dev/doc/effective_go) and [Go Code Review Comments](https://go.dev/wiki/CodeReviewComments). These are the points that matter most here.

**Names**

- Packages are short, lower case and name what they hold: `notes`, `changefeed`. Do not repeat the package in a name: `notes.Service`, not `notes.NotesService`.
- Use the product's words, in code and in the API: organization, team, task, status.
- Short names for short lives (`q`, `tx`, `row`), full names for anything that travels.

**Functions**

- Return early on errors, and keep the normal path at the left edge.
- A function does one thing. The linter stops at 90 lines, but most should be under 50.
- Pass in what a function needs. No global state, no `init()`, and no settings read outside start-up.
- Accept an interface only when there are two real implementations, or to break a circle between modules. Declare it where it is used.

**Errors**

- Never ignore an error. If it truly does not matter, say why.
- Say which step failed when you pass one on. Queries do this by themselves: an error from `q.ListNotes` reads `ListNotes: timed out` in the log. For any other step use `logging.While("read the key", err)`, whose text reaches the log. Text from `fmt.Errorf` does not, because libraries use it to quote values. Compare with `errors.Is` and `errors.As`, never by text.
- Handle an error once. Either log it or return it, not both.
- Errors that a person will see are written for them: what happened and what they can do next. They never contain SQL, table names or another person's data.
- Do not panic because of input or a failed call.

**Context, time and goroutines**

- `ctx` is the first argument. Pass the request's own context down, and never store it.
- Every call to another service has a timeout.
- Every goroutine has a clear end and stops when its context does.
- Let PostgreSQL set saved times with `now()`. Send times in UTC.

**Logging**

- Use the logger that was passed in, with a fixed message, fields, and the request's context, which adds the request ID: `logger.WarnContext(ctx, "github import failed", "repository", id, logging.Cause(err))`.
- Log IDs, never content. Titles, notes, descriptions, emails and tokens stay out of the log.
- Never log an error directly, because it can quote what people wrote. `logging.Cause(err)` keeps only what is safe. Use `logging.Safe("text")` for a new error whose text the log may show.
- Every request already gets one line with its route, status and time. Do not add another for success.

**Comments**

- Explain why, a limit, or something surprising, in a short comment above the declaration. Do not describe what the code already says.
- When you change code, correct the comments around it.

**Dependencies**

- Prefer the standard library. Explain a new dependency in the pull request: what it saves, who maintains it, and what it brings along.

## Database

**Migrations**

- Add a file with the next number to `internal/platform/database/migrations`. Never edit one that is on `main`.
- Write a `Down` part that restores what was there.
- The previous server version keeps running while a migration runs. So add first, move the code over, and remove the old column or table in a later release. A new required column needs a default or a value for existing rows.
- Let the database protect the data with foreign keys, `CHECK` and `UNIQUE`. Include `team_id` or `org_id` in foreign keys, so a row can never point into another team.
- Add an index for a query you have, not one you might have.

**Queries**

- Write SQL in `internal/platform/database/queries`, one file per module. Then run `sqlc generate` with sqlc 1.32.0 in `server/`, and commit the result. Never edit `internal/platform/database/db`, and never build SQL from strings.
- Name the columns you need instead of `SELECT *`. Give every list a limit or a natural bound.
- Do not run a query inside a loop when one query can do it.

**Transactions**

- Use `database.Transaction`, which stops after five seconds. For a query on its own, use `database.New(pool)`. For a team's items, call `changefeed.Begin` first and `Record` last. They check access, take the lock, spot a repeated `Idempotency-Key` and tell other Macs. A new kind of item also needs a loader where `cmd/foglio` registers the change feed. Without one, the feed fails.
- A change and its row in `changes` or `org_member_events` are saved together or not at all.
- Lock in this order: organization memberships by user ID, GitHub installation, repository, project, then teams by ID. A different order can leave two requests waiting for each other forever.
- Never call another service while holding a transaction. Finish it first.

## HTTP API

- Change [`contracts/openapi.yaml`](../contracts/openapi.yaml) in the same pull request. It is what the Mac app is written against.
- Paths use plural nouns, such as `/v1/teams/{team}/notes/{note}`. JSON uses `camelCase`.
- Limit the size of every body, refuse unknown fields, and check lengths before saving.
- People do not all update the Mac app at once. Add optional fields, and do not rename or remove any. Keep the meaning of existing ones.
- Every write to a team's items needs an `Idempotency-Key`, and records a change so other Macs receive it. Sending the same key again changes nothing.
- When someone edits text that another person has changed, never discard either version.

| Status | When |
| --- | --- |
| `400` | The input is wrong |
| `401` | Not signed in, or the session has ended |
| `403` | No access to this organization or team, or the role does not allow it |
| `404` | The item is gone |
| `409` | It conflicts with something that exists |
| `412` | It was changed by someone else since it was read |
| `500` | Our fault. The answer never says why; the log does |
| `502`, `503` | GitHub or the sign-in provider could not be reached |

## Security

- The caller comes from the token, never from the body or the URL.
- Every route checks membership in the organization or team it touches. An ID in the URL proves nothing.
- Every new route has a test in which someone from another team tries it.
- Store only hashes of secrets that Foglio hands out, such as invite codes.
- Text from GitHub, tokens and people is untrusted. Check it before saving or showing it.
- Never commit secrets. `.env` is ignored, and `.env.example` lists the settings without values.

## Tests

- Test through the API against a real PostgreSQL. `testkit.NewTeam(t)` gives you a running API with two teammates and an outsider. Do not mock the database.
- Use a fake only for something outside our control, such as GitHub or the sign-in provider.
- For each feature, cover the normal case, each refusal, someone from another team, a repeated `Idempotency-Key`, and two people at the same time when order matters.
- A migration that changes existing rows has a test that starts with old rows.
- Test pure logic, such as parsing, with a table of cases next to the code.
- A bug fix starts with a test that fails without it.
- A test must not depend on another test, on the order they run in, or on sleeping.
- Tests that need the database fail when there is none. `go test -short ./...` skips them when you want only the quick ones.

## Pull requests

- Work in a [stack](https://github.com/Priyadharshan0903/Foglio/stacks) that starts from `main`, separate from Mac app work. Each layer passes the checks by itself.
- Keep each one to a single purpose. Moving code and changing what it does are two pull requests.
- Say what changed, why, how you tested it, and anything you did not test. Link the issue.

Check before asking for a review:

- [ ] `make server-check` passes.
- [ ] Each new route checks access, and has a test for someone from another team.
- [ ] `contracts/openapi.yaml` and `server/README.md` match the code.
- [ ] The migration works while the previous server version is running.
- [ ] Nothing in the logs or error messages contains what people wrote.
