"""Maya, Ben and Sam, what they can do, and what their Macs show."""

import http.client
import json
import secrets
import time
import uuid

TASK_KEYS = {"id", "ticketNumber", "version", "title", "description", "statusId", "rank", "type", "priority", "project", "assigneeId",
             "labels", "dueAt", "estimate", "parentId", "blockedBy", "createdAt", "updatedAt", "completedAt", "pullRequests"}
NOTE_KEYS = {"id", "version", "title", "body", "folder", "pin", "trashed", "conflictOf", "createdAt", "updatedAt", "trashedAt"}
KEYS = {"task": TASK_KEYS, "note": NOTE_KEYS}
SLOW = 3


def new_id():
    return str(uuid.uuid4())


class Stopped(Exception):
    """The scenario cannot go on, because something it needs did not work."""


class Reply:
    def __init__(self, status, body, headers, seconds):
        self.status, self.body, self.headers, self.seconds = status, body, headers, seconds

    def __getitem__(self, name):
        return self.body[name]

    def __str__(self):
        message = self.body.get("message") if isinstance(self.body, dict) else None
        if self.status == 200 and self.body is None:
            return "200 with nothing in it"
        return f"{self.status} {message}" if message else str(self.status)


class Person:
    """Someone with their own device key. `watch` is called with every request and its reply."""

    def __init__(self, name, port, watch, key=None):
        self.name, self.port, self.watch = name, port, watch
        self.key = key or secrets.token_hex(32)

    def send(self, method, path, body=None, op=None):
        headers = {"Authorization": "Bearer " + self.key}
        if body is not None:
            headers["Content-Type"] = "application/json"
        if op:
            headers["Idempotency-Key"] = op
        connection = http.client.HTTPConnection("127.0.0.1", self.port, timeout=30)
        started = time.monotonic()
        try:
            connection.request(method, path, None if body is None else json.dumps(body), headers)
            answer = connection.getresponse()
            text = answer.read().decode()
        except (OSError, http.client.HTTPException) as error:
            reply = Reply(0, {"message": f"No answer: {error}"}, {}, time.monotonic() - started)
        else:
            try:
                parsed = json.loads(text) if text else None
            except ValueError:
                parsed = text
            reply = Reply(answer.status, parsed, dict(answer.getheaders()), time.monotonic() - started)
        finally:
            connection.close()
        self.watch(self, method, path, body, op, reply)
        return reply


class Mac:
    """A copy of the team's items, kept up to date the way the contract tells an app to."""

    def __init__(self, person, team):
        self.person, self.team, self.items, self.cursor = person, team, {}, 0

    def sync(self):
        """Returns the reply that stopped it, or None when it is up to date."""
        while True:
            reply = self.person.send("GET", f"/v1/teams/{self.team}/changes?after={self.cursor}")
            if reply.status != 200 or not isinstance(reply.body, dict):
                return reply
            for change in reply["changes"]:
                self.apply(change)
            if reply["hasMore"] and reply["cursor"] <= self.cursor:
                raise Stopped("The change feed says there is more, but its cursor does not move.")
            self.cursor = reply["cursor"]
            if not reply["hasMore"]:
                return None

    def apply(self, change):
        item = change.get(change["kind"])
        if item is not None:
            self.items[change["id"]] = {"kind": change["kind"], **item}
            return
        self.items.pop(change["id"], None)
        for other in self.items.values():
            for link in ("parentId", "conflictOf"):
                if other.get(link) == change["id"]:
                    other[link] = None
            if change["id"] in other.get("blockedBy", []):
                other["blockedBy"].remove(change["id"])

    def problems(self):
        """What is wrong with this copy, compared with starting again from nothing."""
        fresh, found = Mac(self.person, self.team), []
        if (reply := self.sync() or fresh.sync()) is not None:
            return [f"{self.person.name}'s Mac cannot sync: {reply}"]
        for id in sorted(self.items.keys() | fresh.items.keys()):
            mine, theirs = self.items.get(id), fresh.items.get(id)
            if mine is None or theirs is None:
                found.append(f"{self.person.name}'s Mac {'misses' if mine is None else 'still shows'} \"{(mine or theirs)['title']}\"")
            elif mine != theirs:
                fields = [name for name in theirs if mine.get(name) != theirs[name]]
                found.append(f"{self.person.name}'s Mac shows an old {', '.join(fields)} for \"{theirs['title']}\"")
        for item in fresh.items.values():
            if missing := KEYS[item["kind"]] - item.keys():
                found.append(f"A {item['kind']} is sent without {', '.join(sorted(missing))}")
            for link in [item.get("parentId"), item.get("conflictOf"), *item.get("blockedBy", [])]:
                if link and link not in fresh.items:
                    found.append(f"\"{item['title']}\" links to an item that does not exist")
        return found

    def board(self, statuses, ticket_key):
        """The team's tasks as columns of text, with subtasks under their story."""
        tasks = sorted((i for i in self.items.values() if i["kind"] == "task"), key=lambda t: (t["rank"], t["id"]))
        lines = []

        def show(task, depth):
            lines.append(f"{'    ' * depth}  {ticket_key}-{task['ticketNumber']} [{task['type']}] {task['title']}"
                         + ("  (assigned)" if task["assigneeId"] else "") + (f"  (blocked by {len(task['blockedBy'])})" if task["blockedBy"] else ""))
            for child in tasks:
                if child["parentId"] == task["id"] and depth < 8:
                    show(child, depth + 1)

        for status in statuses:
            lines.append(status["name"])
            for task in tasks:
                if task["statusId"] == status["id"] and not task["parentId"]:
                    show(task, 0)
        notes = [i for i in self.items.values() if i["kind"] == "note"]
        lines += ["Notes"] + [f"  {n['folder']}/{n['title']}{' (in the trash)' if n['trashed'] else ''}" for n in notes] if notes else []
        return "\n".join(lines)


class Stage:
    """One run of one scenario. Its people are new, so scenarios cannot affect each other."""

    def __init__(self, port):
        self.steps, self.failures, self.known, self.macs = [], [], {}, []
        self.maya, self.ben, self.sam = (Person(name, port, self.record) for name in ("Maya", "Ben", "Sam"))

    def record(self, person, method, path, body, op, reply):
        self.steps.append({"who": person.name, "method": method, "path": path, "body": body, "op": op, "status": reply.status, "reply": reply.body})
        what = f"{method} {path.split('?')[0]}"
        if reply.status == 0 or reply.status >= 500:
            self.fail("The server never fails", f"{what} gave {reply}")
        elif reply.status >= 400 and not (isinstance(reply.body, dict) and reply.body.get("message")):
            self.fail("Every refusal has a message for the person", f"{what} gave {reply.status} {reply.body}")
        elif reply.status == 200 and not isinstance(reply.body, dict):
            self.fail("Every successful reply has its content", f"{what} gave 200 with {'nothing' if reply.body is None else 'text that is not JSON'}")
        if reply.status and "X-Request-Id" not in reply.headers:
            self.fail("Every reply has a request ID", what)
        if reply.seconds > SLOW:
            self.fail(f"Every reply comes within {SLOW} seconds", f"{what} took {reply.seconds:.1f} s")

    def fail(self, rule, got):
        self.failures.append({"rule": rule, "got": str(got), "after_step": len(self.steps)})

    def check(self, rule, right, got="", known=None):
        """Notes a broken rule and goes on. `known` is the issue that already covers it."""
        if known:
            self.known.setdefault(known, []).append((rule, bool(right), str(got)))
        elif not right:
            self.fail(rule, got)
        return right

    def must(self, reply, status=200, rule=None):
        """For a step that the rest of the scenario needs."""
        if reply.status != status or (status == 200 and not isinstance(reply.body, dict)):
            self.fail(rule or f"This step gives {status}", reply)
            raise Stopped
        return reply

    def refused(self, rule, reply, *statuses, known=None):
        return self.check(rule, reply.status in statuses, reply, known)

    # What people do.

    def organization(self, name="Studio", team="Platform"):
        reply = self.must(self.maya.send("POST", "/v1/orgs", {"organizationName": name, "teamName": team}), rule="Maya can create an organization")
        self.org, self.team = reply["organizations"][0]["id"], reply["selectedTeamId"]
        return reply

    def join(self, person, team=None):
        code = self.must(self.maya.send("POST", f"/v1/teams/{team or self.team}/invites", {}), rule="Maya can invite someone")["code"]
        return self.must(person.send("POST", "/v1/invites/accept", {"code": code}), rule=f"{person.name} can join with an invite")

    def set_up(self):
        """Maya's organization with Ben in it, and a Mac for each."""
        self.organization()
        self.join(self.ben)
        self.macs = [Mac(self.maya, self.team), Mac(self.ben, self.team)]
        members = self.must(self.maya.send("GET", f"/v1/orgs/{self.org}/members"))["members"]
        self.maya.id = next(m["userId"] for m in members if m["isCurrentUser"])
        self.ben.id = next(m["userId"] for m in members if not m["isCurrentUser"])

    def try_create(self, person, title="Something to do", kind="tasks", op=None, team=None, **fields):
        basics = {"title": title, "statusId": "todo", "rank": "a0"} if kind == "tasks" else {"title": title, "folder": "Scratch"}
        return person.send("POST", f"/v1/teams/{team or self.team}/{kind}", {"id": new_id(), **basics, **fields}, op or new_id())

    def create(self, person, title="Something to do", **fields):
        return self.must(self.try_create(person, title, **fields), rule=f"{person.name} can create \"{title}\"").body

    def edit(self, person, item, op=None, kind="tasks", **fields):
        return person.send("PATCH", f"/v1/teams/{self.team}/{kind}/{item['id']}", fields, op or new_id())

    def delete(self, person, item, op=None, kind="tasks"):
        return person.send("DELETE", f"/v1/teams/{self.team}/{kind}/{item['id']}", op=op or new_id())

    def see(self, person):
        """Everything this person's Mac would show after starting from nothing."""
        mac = Mac(person, self.team)
        if (reply := mac.sync()) is not None:
            self.fail(f"{person.name} can sync", reply)
            raise Stopped
        return mac.items

    def sync(self):
        for mac in self.macs:
            mac.sync()

    def finish(self):
        for mac in self.macs:
            for problem in mac.problems():
                self.fail("Every Mac ends up with the same items", problem)
