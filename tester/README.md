# Foglio tester

Maya and Ben use Foglio's team server the way two real people would. They create an organization, add stories, tasks, bugs and subtasks, edit the same things at once, and report what breaks. Everything happens in a throwaway database, never in a real library.

This lives on the `tester` branch and stays out of `main`, so nobody's agent loads it during normal work. It tests a copy of any version you name, so the branch does not need to follow `main`.

## Set up

You need Git, Go, Python 3.12 or newer, and Docker running. Give the branch its own folder, next to your normal one:

```sh
git worktree add ../Foglio-tester tester
cd ../Foglio-tester
```

## Use it

```sh
git fetch
tester/tester check                          # every scenario on origin/main, with a report
tester/tester check --from origin/my-branch  # another branch or commit
tester/tester check --from ../Foglio         # a folder, with changes that are not committed
tester/tester eval                           # plants bugs and counts how many are found
```

The report is `.build/tester/report.md`. It shows the broken rule, what happened, and the steps. A failed scenario runs twice, so you can see whether it happens every time.

To let Claude look for new bugs, or to ask "what happens if…", open Claude Code in this folder and ask. It uses the [foglio-tester skill](../.agents/skills/foglio-tester/SKILL.md). You can also try things yourself:

```sh
tester/tester up --ready
tester/tester as maya POST '/v1/teams/{team}/tasks' '{"id": "{new}", "title": "Story", "type": "story", "statusId": "todo", "rank": "a0"}' --save story
tester/tester as ben PATCH '/v1/teams/{team}/tasks/{story}' '{"title": "Better title"}'
tester/tester show ben
tester/tester down
```

## How it is built

| File | What it does |
| --- | --- |
| `world.py` | Copies and builds the server, and gives it a database |
| `people.py` | Maya, Ben and Sam (who was never invited), and the Mac that follows each one's team |
| `scenarios.py` | What they try, and the rule for each result |
| `planted.py` | Bugs to put in on purpose |
| `report.py` | The summary and the report |

Some rules hold for every request: the server never fails, every success has content, every refusal has a message, and every answer comes within three seconds. After each scenario, both Macs must show the same as a Mac that starts from nothing.

**Add a scenario** for each new feature and each bug that was found. Take the rule from `contracts/openapi.yaml`, not from what the server does today. Use `known=<issue>` when an open issue already covers it. Then add a planted bug that breaks the rule, and check that `eval` finds it.

## What it does not cover

- The Mac app: its screens, clicks, or how it handles an answer. Maya and Ben's Macs here are a small stand-in.
- GitHub links, real sign-in and invitation emails.
- Running by itself on a schedule.
