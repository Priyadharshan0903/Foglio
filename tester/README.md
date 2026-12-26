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

### See it in the Mac app

On a Mac with macOS 26 or newer, the real app can open the same team and take pictures of it:

```sh
tester/tester up --filled        # a team with stories, tasks, bugs, long names and other scripts
tester/tester pictures           # Maya's app, then Ben's
tester/tester pictures ben --task PLAT-1,PLAT-4 --from ../Foglio
```

The pictures go to `.build/tester/pictures/<person>/`: the board in light, dark and a narrow window, the list, the timeline, open stories, Today, organizations and members. Small windows appear for a few seconds while it works. The command also compares every task in the app with the server and fails if one differs, or if opening the app changed something.

It builds a copy of the app in `.build/tester/app`, with its own empty library and settings. The first build takes a few minutes, later ones a few seconds. Somebody still has to look at the pictures, because the command cannot tell whether they look right.

## How it is built

| File | What it does |
| --- | --- |
| `world.py` | Copies and builds the server, and gives it a database |
| `people.py` | Maya, Ben and Sam (who was never invited), and the Mac that follows each one's team |
| `example.py` | The team for pictures, with text that breaks layouts |
| `pictures.py`, `pictures.swift` | Builds the app, takes the pictures and compares the tasks |
| `scenarios.py` | What they try, and the rule for each result |
| `planted.py` | Bugs to put in on purpose |
| `report.py` | The summary and the report |

Some rules hold for every request: the server never fails, every success has content, every refusal has a message, and every answer comes within three seconds. After each scenario, both Macs must show the same as a Mac that starts from nothing.

**Add a scenario** for each new feature and each bug that was found. Take the rule from `contracts/openapi.yaml`, not from what the server does today. Use `known=<issue>` when an open issue already covers it. Then add a planted bug that breaks the rule, and check that `eval` finds it.

## What it does not cover

- Clicks, typing and dragging in the Mac app. Pictures show pages that were opened for it, and `check` and `eval` use a small stand-in for the app.
- The assignee in the app. It does not show the server's assignee yet (#155), so the comparison leaves it out.
- GitHub links, real sign-in and invitation emails.
- Running by itself on a schedule.
