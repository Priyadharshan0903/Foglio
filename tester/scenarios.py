"""What Maya and Ben try, and the rule for each result.

Rules come from contracts/openapi.yaml, or from an issue when one is named. A scenario
gets a Stage with new people. Give a check `known=<issue>` when an open issue covers it.
"""

from concurrent.futures import ThreadPoolExecutor

from people import new_id

ALL = []


def scenario(title):
    def add(play):
        play.title, play.id = title, play.__name__.replace("_", "-")
        ALL.append(play)
        return play
    return add


def together(*actions):
    """Runs the actions at the same moment and returns their results in order."""
    with ThreadPoolExecutor(len(actions)) as pool:
        return [f.result() for f in [pool.submit(a) for a in actions]]


# Organizations and people


@scenario("Maya creates an organization and Ben joins it")
def onboarding(s):
    s.check("A new person has no organizations", s.must(s.maya.send("GET", "/v1/orgs"))["organizations"] == [])
    made = s.organization()
    org = made["organizations"][0]
    s.check("The creator is the owner", org["role"] == "owner", org["role"])
    s.check("The ticket key is the first four letters of the team's name", org["teams"][0]["ticketKey"] == "PLAT", org["teams"][0]["ticketKey"])
    code = s.must(s.maya.send("POST", f"/v1/teams/{s.team}/invites", {}))["code"]
    joined = s.must(s.ben.send("POST", "/v1/invites/accept", {"code": code}), rule="Ben can join with an invite")
    s.check("Joining opens the invited team", joined["selectedTeamId"] == s.team)
    s.check("Someone who joins is a member", joined["organizations"][0]["role"] == "member", joined["organizations"][0]["role"])
    s.refused("An invite works once", s.sam.send("POST", "/v1/invites/accept", {"code": code}), 400)
    s.refused("A made-up invite is refused", s.sam.send("POST", "/v1/invites/accept", {"code": "A" * 43}), 400)
    for person in (s.maya, s.ben):
        members = s.must(person.send("GET", f"/v1/orgs/{s.org}/members"))["members"]
        s.check(f"{person.name} sees both members", sorted(m["role"] for m in members) == ["member", "owner"], members)
        s.check(f"One of them is marked as {person.name}", sum(m["isCurrentUser"] for m in members) == 1)
    statuses = [x["id"] for x in s.must(s.ben.send("GET", f"/v1/teams/{s.team}/statuses"))["statuses"]]
    s.check("A new team has the four default columns in order", statuses == ["backlog", "todo", "in_progress", "done"], statuses)


@scenario("Two people use the same invite at the same moment")
def invite_race(s):
    s.organization()
    for _ in range(5):
        code = s.must(s.maya.send("POST", f"/v1/teams/{s.team}/invites", {}))["code"]
        replies = together(*(lambda p=p: p.send("POST", "/v1/invites/accept", {"code": code}) for p in (s.ben, s.sam)))
        s.check("Only one person gets in", [r.status for r in replies].count(200) <= 1, [str(r) for r in replies])
        for member in s.must(s.maya.send("GET", f"/v1/orgs/{s.org}/members"))["members"]:
            if not member["isCurrentUser"]:
                s.maya.send("DELETE", f"/v1/orgs/{s.org}/members/{member['userId']}")


@scenario("Sam, who was never invited, tries to get in")
def outsider(s):
    s.set_up()
    s.must(s.sam.send("POST", "/v1/orgs", {"organizationName": "Elsewhere", "teamName": "Other"}))
    task = s.create(s.maya, "Private plan")
    team, org = f"/v1/teams/{s.team}", f"/v1/orgs/{s.org}"
    tries = {
        "read the members": ("GET", org + "/members", None), "read the changes": ("GET", team + "/changes", None),
        "read the statuses": ("GET", team + "/statuses", None), "invite someone": ("POST", team + "/invites", {}),
        "create a team": ("POST", org + "/teams", {"teamName": "Mine"}),
        "remove Ben": ("DELETE", f"{org}/members/{s.ben.id}", None),
        "change Ben's role": ("PATCH", f"{org}/members/{s.ben.id}", {"role": "admin"}),
    }
    for what, (method, path, body) in tries.items():
        s.refused(f"An outsider cannot {what}", s.sam.send(method, path, body), 403)
    s.refused("An outsider cannot create a task", s.try_create(s.sam), 403)
    s.refused("An outsider cannot edit a task", s.edit(s.sam, task, title="Mine now"), 403)
    s.refused("An outsider cannot delete a task", s.delete(s.sam, task), 403)
    s.refused("Someone without a key is refused", type(s.sam)("Nobody", s.sam.port, s.record, "x").send("GET", "/v1/orgs"), 401)


@scenario("Ben tries what only owners and admins can do")
def roles(s):
    s.set_up()
    org, team = f"/v1/orgs/{s.org}", f"/v1/teams/{s.team}"
    ben, maya = f"{org}/members/{s.ben.id}", f"{org}/members/{s.maya.id}"
    s.refused("A member cannot invite", s.ben.send("POST", team + "/invites", {}), 403)
    s.refused("A member cannot create a team", s.ben.send("POST", org + "/teams", {"teamName": "Design"}), 403)
    s.refused("A member cannot promote themselves", s.ben.send("PATCH", ben, {"role": "admin"}), 403)
    s.refused("A member cannot remove the owner", s.ben.send("DELETE", maya), 403)
    s.must(s.maya.send("PATCH", ben, {"role": "admin"}), 204, "The owner can make Ben an admin")
    s.join(s.sam)
    sam = next(m["userId"] for m in s.must(s.ben.send("GET", org + "/members"))["members"] if m["userId"] not in (s.maya.id, s.ben.id))
    s.must(s.ben.send("PATCH", f"{org}/members/{sam}", {"role": "admin"}), 204, "An admin can promote a member")
    s.refused("An admin cannot remove another admin", s.ben.send("DELETE", f"{org}/members/{sam}"), 403)
    s.refused("An admin cannot demote another admin", s.ben.send("PATCH", f"{org}/members/{sam}", {"role": "member"}), 403)
    s.refused("An admin cannot demote the owner", s.ben.send("PATCH", maya, {"role": "member"}), 403)
    s.refused("The owner cannot leave by removing themselves", s.maya.send("DELETE", maya), 403)
    s.refused("Nobody can be made an owner", s.maya.send("PATCH", ben, {"role": "owner"}), 400)


@scenario("Maya removes Ben, then invites him again")
def removed_member(s):
    s.set_up()
    task = s.create(s.maya, "Assigned to Ben", assigneeId=s.ben.id)
    s.must(s.maya.send("DELETE", f"/v1/orgs/{s.org}/members/{s.ben.id}"), 204, "The owner can remove Ben")
    s.macs = s.macs[:1]
    s.refused("Someone who was removed cannot read", s.ben.send("GET", f"/v1/teams/{s.team}/changes"), 403)
    s.refused("Someone who was removed cannot edit", s.edit(s.ben, task, title="Still here"), 403)
    s.check("They no longer see the organization", s.must(s.ben.send("GET", "/v1/orgs"))["organizations"] == [])
    edited = s.must(s.edit(s.maya, task, title="Hand over"), rule="A task whose assignee left can still be edited")
    s.check("A task keeps an assignee who left", edited["assigneeId"] == s.ben.id, edited["assigneeId"])
    s.refused("Nobody can be assigned after they left", s.try_create(s.maya, assigneeId=s.ben.id), 400)
    again = s.join(s.ben)
    s.check("Someone who comes back is a member again", again["organizations"][0]["role"] == "member")
    s.check("They see the team's tasks again", task["id"] in s.see(s.ben))


@scenario("A second team in the same organization")
def second_team(s):
    s.set_up()
    first = s.create(s.maya, "In the first team")
    made = s.must(s.maya.send("POST", f"/v1/orgs/{s.org}/teams", {"teamName": "Platform"}), rule="The owner can add a team")
    second = made["selectedTeamId"]
    keys = sorted(t["ticketKey"] for t in made["organizations"][0]["teams"])
    s.check("A second team with the same name gets the next key", keys == ["PLAT", "PLAT2"], keys)
    s.refused("A ticket key can be used once", s.maya.send("POST", f"/v1/orgs/{s.org}/teams", {"teamName": "X", "ticketKey": "PLAT"}), 409)
    s.refused("Ben is not in a team that he was not invited to", s.ben.send("GET", f"/v1/teams/{second}/changes"), 403)
    s.refused("Ben cannot create a task there", s.try_create(s.ben, team=second), 403)
    s.refused("A task cannot have a parent in another team", s.try_create(s.maya, team=second, parentId=first["id"]), 400)
    s.refused("A task cannot be blocked by a task in another team", s.try_create(s.maya, team=second, blockedBy=[first["id"]]), 400)
    s.refused("Ben cannot be assigned in a team that he is not in", s.try_create(s.maya, team=second, assigneeId=s.ben.id), 400)
    own = s.must(s.try_create(s.maya, team=second))
    s.check("Each team counts its own tickets", own["ticketNumber"] == 1, own["ticketNumber"])


# Stories, tasks, bugs and subtasks


@scenario("A story with a subtask and a sub-bug")
def story(s):
    s.set_up()
    story = s.create(s.maya, "Invite by link", type="story")
    subtask = s.create(s.ben, "Design the page", parentId=story["id"])
    bug = s.create(s.ben, "The link opens twice", type="bug", parentId=story["id"], priority=1)
    alone = s.create(s.maya, "Water the plants")
    s.check("Tickets are numbered in order", [t["ticketNumber"] for t in (story, subtask, bug, alone)] == [1, 2, 3, 4])
    s.check("A task is the default type", subtask["type"] == "task", subtask["type"])
    s.check("Text that was not sent is empty", alone["description"] == "" and alone["labels"] == [] and alone["blockedBy"] == [])
    s.sync()
    for person in (s.maya, s.ben):
        items = s.see(person)
        s.check(f"{person.name} sees all four", len(items) == 4, len(items))
        s.check(f"{person.name} sees both under the story", all(items[t["id"]]["parentId"] == story["id"] for t in (subtask, bug)))
    other = s.create(s.maya, "Second story", type="story")
    moved = s.must(s.edit(s.ben, subtask, parentId=other["id"]), rule="A subtask can move to another story")
    s.check("The subtask has its new story", moved["parentId"] == other["id"])
    freed = s.must(s.edit(s.ben, subtask, parentId=None), rule="A subtask can leave its story")
    s.check("It is an ordinary task again", freed["parentId"] is None)


@scenario("Subtasks where the Mac app does not allow them")
def subtask_rule(s):
    s.set_up()
    story, task = s.create(s.maya, "Story", type="story"), s.create(s.maya, "Task")
    s.create(s.maya, "Subtask", parentId=story["id"])
    s.refused("A task cannot have subtasks", s.try_create(s.ben, "Under a task", parentId=task["id"]), 400, known=153)
    s.refused("A story cannot be inside a story", s.try_create(s.ben, "Nested", type="story", parentId=story["id"]), 400, known=153)
    s.refused("A story with subtasks cannot become a task", s.edit(s.ben, story, type="task"), 400, known=153)


@scenario("Maya deletes a story while Ben is working on it")
def deleted_story(s):
    s.set_up()
    story = s.create(s.maya, "Old plan", type="story")
    subtask = s.create(s.ben, "Part of the plan", parentId=story["id"])
    waiting = s.create(s.ben, "Waits for the plan", blockedBy=[story["id"]])
    s.sync()
    s.must(s.delete(s.maya, story), 204, "A story can be deleted")
    s.refused("An edit to a deleted task is dropped", s.edit(s.ben, story, title="New plan"), 404)
    s.refused("A task is deleted once", s.delete(s.ben, story), 404)
    s.sync()
    items = s.see(s.ben)
    s.check("The story is gone", story["id"] not in items)
    s.check("Its subtask stays, without a parent", items.get(subtask["id"], {}).get("parentId", "gone") is None, items.get(subtask["id"]))
    s.check("Nothing waits for it any more", items.get(waiting["id"], {}).get("blockedBy") == [], items.get(waiting["id"]))
    s.refused("The ID of a deleted task stays used",
              s.maya.send("POST", f"/v1/teams/{s.team}/tasks", {"id": story["id"], "title": "Back", "statusId": "todo", "rank": "a0"}, new_id()), 409)
    s.check("Its ticket number is not used again", s.create(s.maya, "Next")["ticketNumber"] == 4)


@scenario("A task moves to Done and back")
def done(s):
    s.set_up()
    task = s.create(s.maya)
    s.check("A new task is not completed", task["completedAt"] is None)
    finished = s.must(s.edit(s.ben, task, statusId="done"))
    s.check("Done sets when it was completed", finished["completedAt"] is not None)
    renamed = s.must(s.edit(s.maya, task, title="Renamed"))
    s.check("Editing it keeps when it was completed", renamed["completedAt"] == finished["completedAt"], renamed["completedAt"])
    back = s.must(s.edit(s.maya, task, statusId="in_progress"))
    s.check("Moving it back clears that", back["completedAt"] is None, back["completedAt"])
    s.check("A task created in Done is completed", s.create(s.ben, statusId="done")["completedAt"] is not None)


@scenario("Tasks that would wait for each other forever")
def circles(s):
    s.set_up()
    a, b, c = (s.create(s.maya, name) for name in "ABC")
    s.must(s.edit(s.maya, a, blockedBy=[b["id"]]))
    s.must(s.edit(s.maya, b, blockedBy=[c["id"]]))
    s.refused("Three tasks cannot block each other in a circle", s.edit(s.ben, c, blockedBy=[a["id"]]), 400)
    s.refused("A task cannot block itself", s.edit(s.ben, c, blockedBy=[c["id"]]), 400)
    s.refused("A task cannot be its own parent", s.edit(s.ben, c, parentId=c["id"]), 400)
    for _ in range(8):
        x, y = s.create(s.maya, "X"), s.create(s.maya, "Y")
        replies = together(lambda: s.edit(s.maya, x, blockedBy=[y["id"]]), lambda: s.edit(s.ben, y, blockedBy=[x["id"]]))
        s.check("Two people cannot make a circle together", sorted(r.status for r in replies) == [200, 400], [str(r) for r in replies])


# Working at the same time


@scenario("Maya and Ben edit different fields of one task")
def different_fields(s):
    s.set_up()
    task = s.create(s.maya, "Shared")
    for turn in range(8):
        together(lambda: s.edit(s.maya, task, title=f"Title {turn}"), lambda: s.edit(s.ben, task, priority=turn % 5, labels=[f"turn {turn}"]))
        now = s.see(s.maya)[task["id"]]
        s.check("Both edits are kept", (now["title"], now["priority"], now["labels"]) == (f"Title {turn}", turn % 5, [f"turn {turn}"]), now)
    s.check("Each edit counts as one version", now["version"] == 17, now["version"])


@scenario("Maya and Ben rewrite the same description")
def same_description(s):
    s.set_up()
    task = s.create(s.maya, "Plan", description="First draft")
    s.must(s.edit(s.maya, task, description="Maya's text", baseVersion=task["version"]))
    late = s.edit(s.ben, task, description="Ben's text", title="Ben's title", baseVersion=task["version"])
    s.refused("A description that someone else changed is not overwritten", late, 412)
    now = s.see(s.ben)[task["id"]]
    s.check("Nothing from the refused edit is saved", (now["title"], now["description"]) == ("Plan", "Maya's text"), now)
    s.refused("A new description needs the version it started from", s.edit(s.ben, task, description="No version"), 400)
    s.must(s.edit(s.maya, task, priority=2))
    s.must(s.edit(s.ben, task, description="Ben's new text", baseVersion=now["version"]), rule="An edit to another field does not block a new description")
    for turn in range(6):
        version = s.see(s.maya)[task["id"]]["version"]
        replies = together(*(lambda p=p: s.edit(p, task, description=f"{p.name} {turn}", baseVersion=version) for p in (s.maya, s.ben)))
        s.check("When both save at once, one is told", sorted(r.status for r in replies) == [200, 412], [str(r) for r in replies])


@scenario("Both create tasks at the same moment")
def ticket_numbers(s):
    s.set_up()
    replies = together(*(lambda p=p, n=n: s.try_create(p, f"{p.name} {n}") for n in range(12) for p in (s.maya, s.ben)))
    numbers = sorted(s.must(r)["ticketNumber"] for r in replies)
    s.check("Every ticket has its own number, without gaps", numbers == list(range(1, 25)), numbers)


@scenario("A Mac sends an edit again because it saw no answer")
def retries(s):
    s.set_up()
    op, id = new_id(), new_id()
    body = {"id": id, "title": "Once", "statusId": "todo", "rank": "a0"}
    first = s.must(s.maya.send("POST", f"/v1/teams/{s.team}/tasks", body, op))
    again = s.must(s.maya.send("POST", f"/v1/teams/{s.team}/tasks", body, op), rule="Sending a create again works")
    s.check("It does not create a second ticket", again["ticketNumber"] == first["ticketNumber"] and len(s.see(s.maya)) == 1)
    op = new_id()
    s.must(s.edit(s.maya, first, op, title="Maya's title"))
    s.must(s.edit(s.ben, first, title="Ben's newer title"))
    repeated = s.must(s.edit(s.maya, first, op, title="Maya's title"), rule="Sending an edit again works")
    s.check("A repeated edit does not undo Ben's newer one", repeated["title"] == "Ben's newer title", repeated["title"])
    other = s.create(s.maya, "Another")
    s.refused("One operation ID is for one item", s.edit(s.maya, other, op, title="Mixed up"), 409)
    op = new_id()
    s.must(s.delete(s.maya, first, op), 204)
    s.must(s.delete(s.maya, first, op), 204, "Sending a delete again works")
    s.refused("Every edit needs an operation ID", s.maya.send("PATCH", f"/v1/teams/{s.team}/tasks/{other['id']}", {"title": "No ID"}), 400)


@scenario("Ben's Mac was off while a lot happened")
def catching_up(s):
    s.set_up()
    tasks = [s.create(s.maya, f"Task {n}") for n in range(130)]
    s.macs[1].sync()
    for task in tasks[:110]:
        s.must(s.edit(s.maya, task, title=task["title"] + ", edited"))
    for task in tasks[100:125]:
        s.must(s.delete(s.maya, task), 204)
    page = s.must(s.ben.send("GET", f"/v1/teams/{s.team}/changes?after=0"))
    s.check("A page has at most 100 changes", len(page["changes"]) == 100 and page["hasMore"], (len(page["changes"]), page["hasMore"]))
    seen = [c["id"] for c in page["changes"]]
    s.check("Each item comes once", len(seen) == len(set(seen)))
    s.macs[1].sync()
    s.check("Ben has the 105 tasks that are left", len(s.macs[1].items) == 105, len(s.macs[1].items))
    ahead = s.ben.send("GET", f"/v1/teams/{s.team}/changes?after=999999")
    s.refused("A Mac that is ahead of the server is told to start again", ahead, 409)


# Fields


@scenario("Values that Foglio does not accept")
def bad_values(s):
    s.set_up()
    task = s.create(s.maya, "Good", assigneeId=s.ben.id, estimate=3)
    bad = {
        "an empty title": {"title": ""}, "a title of only spaces": {"title": "   "}, "a title that is too long": {"title": "x" * 501},
        "no title": {"title": None}, "a title that is a number": {"title": 5}, "an unknown status": {"statusId": "nope"},
        "a rank with symbols": {"rank": "a-1"}, "an unknown type": {"type": "epic"}, "a priority of 5": {"priority": 5},
        "a negative priority": {"priority": -1}, "a priority of 1.5": {"priority": 1.5}, "a negative estimate": {"estimate": -1},
        "an estimate that is too large": {"estimate": 2**31}, "21 labels": {"labels": [str(n) for n in range(21)]}, "no label list": {"labels": None},
        "a long label": {"labels": ["x" * 81]}, "a missing parent": {"parentId": new_id()}, "a parent that is not an ID": {"parentId": "story"},
        "a missing blocker": {"blockedBy": [new_id()]}, "the same blocker twice": {"blockedBy": [task["id"], task["id"]]},
        "an assignee who does not exist": {"assigneeId": new_id()}, "a date that is not a date": {"dueAt": "tomorrow"},
        "a long project": {"project": "x" * 121}, "a field that does not exist": {"color": "red"},
        "its own ticket number": {"ticketNumber": 99}, "a hidden character": {"title": "a\x00b"},
    }
    for what, fields in bad.items():
        s.refused(f"A new task cannot have {what}", s.try_create(s.maya, **fields), 400)
        if what != "the same blocker twice":
            s.refused(f"An edit cannot set {what}", s.edit(s.ben, task, **fields), 400)
    items = s.see(s.maya)
    s.check("None of those were saved", list(items) == [task["id"]] and items[task["id"]]["version"] == 1, len(items))
    cleared = s.must(s.edit(s.ben, task, assigneeId=None, estimate=None), rule="An assignee and an estimate can be cleared")
    s.check("Clearing works", cleared["assigneeId"] is None and cleared["estimate"] is None)
    s.refused("An organization needs a name", s.maya.send("POST", "/v1/orgs", {"organizationName": "  ", "teamName": "X"}), 400)


@scenario("A due date that is too far away to send back")
def extreme_dates(s):
    s.set_up()
    s.create(s.maya, "An ordinary task", dueAt="2027-01-31T09:00:00Z")
    task = s.create(s.maya, "Another one")
    for date in ("9999-12-31T23:59:59-10:00", "0000-01-01T00:00:00+10:00"):
        s.refused(f"A new task cannot be due at {date}", s.try_create(s.ben, "Far away", dueAt=date), 400)
        s.refused(f"A task cannot move to {date}", s.edit(s.ben, task, dueAt=date), 400)


@scenario("A label that is null")
def null_label(s):
    s.set_up()
    s.refused("Every label is text", s.try_create(s.maya, labels=[None]), 400)


@scenario("Unusual text comes back exactly as it was written")
def unusual_text(s):
    s.set_up()
    texts = ["Ünïcödé 👩‍👩‍👧 日本語", "עברית and العربية", "<script>alert(1)</script> & \"quotes\"", "' OR 1=1; --", "tab\tand\nnew line", "x" * 500]
    for text in texts:
        task = s.create(s.maya, text, description=text * 3, labels=[text[:80]], project=text[:120])
        seen = s.see(s.ben)[task["id"]]
        same = (seen["title"], seen["description"], seen["labels"], seen["project"]) == (text, text * 3, [text[:80]], text[:120])
        s.check("Text is not changed", same, seen["title"])
    big = "Long line.\n" * 23_000
    task = s.create(s.maya, "Long description", description=big)
    s.check("A very long description is kept", s.see(s.ben)[task["id"]]["description"] == big)
    s.refused("A description over the limit is refused", s.try_create(s.maya, description="x" * 262_145), 400, 413)


# Notes


@scenario("Maya and Ben write in the same note")
def note_conflict(s):
    s.set_up()
    note = s.must(s.try_create(s.maya, "Meeting", kind="notes", body="Start"))["note"]
    s.must(s.edit(s.maya, note, kind="notes", body="Maya's text", baseVersion=note["version"]))
    op = new_id()
    late = s.must(s.edit(s.ben, note, op, kind="notes", body="Ben's text", title="Renamed", baseVersion=note["version"]),
                  rule="A late edit to a note is accepted")
    copy = late.body.get("conflictCopy")
    s.check("The saved text stays", late["note"]["body"] == "Maya's text", late["note"]["body"])
    s.check("The other fields are still changed", late["note"]["title"] == "Renamed", late["note"]["title"])
    if s.check("Ben's text is kept as a copy", copy and copy["body"] == "Ben's text" and copy["conflictOf"] == note["id"], copy):
        s.check("The copy's ID is the operation ID", copy["id"] == op, copy["id"])
    s.must(s.edit(s.ben, note, op, kind="notes", body="Ben's text", title="Renamed", baseVersion=note["version"]))
    items = s.see(s.maya)
    s.check("Sending it again makes no second copy", len(items) == 2, len(items))
    s.check("Nobody's text is lost", {i["body"] for i in items.values()} == {"Maya's text", "Ben's text"}, [i["body"] for i in items.values()])


@scenario("A note goes to the trash and Ben restores it")
def note_trash(s):
    s.set_up()
    note = s.must(s.try_create(s.maya, "Old notes", kind="notes", body="Text"))["note"]
    s.refused("A note outside the trash cannot be deleted for good", s.delete(s.maya, note, kind="notes"), 409)
    trashed = s.must(s.edit(s.maya, note, kind="notes", trashed=True))["note"]
    s.check("The trash has a date", trashed["trashed"] and trashed["trashedAt"], trashed["trashedAt"])
    s.must(s.edit(s.ben, note, kind="notes", trashed=False), rule="Ben can restore it")
    s.refused("A restored note is safe from an old view of the trash", s.delete(s.maya, note, kind="notes"), 409)
    s.sync()
    s.must(s.edit(s.maya, note, kind="notes", trashed=True))
    s.must(s.delete(s.maya, note, kind="notes"), 204, "A note in the trash can be deleted")
    s.refused("An edit to a deleted note is refused", s.edit(s.ben, note, kind="notes", title="Back"), 404)
