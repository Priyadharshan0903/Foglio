"""Pictures of the Mac app showing the test server's team, and whether the app holds the same tasks."""

import datetime
import json
import os
import platform
import shutil
import subprocess
import tempfile
import pathlib

from people import Mac
from world import ROOT, WORK, Problem, run

APP = WORK / "app"
PARTS = ("Package.swift", "Sources", "Tests", "scripts")


def copy_app(source):
    """Updates one lasting copy, so the next build only compiles what changed."""
    APP.mkdir(parents=True, exist_ok=True)
    path = pathlib.Path(source).expanduser()
    with tempfile.TemporaryDirectory(prefix="foglio-tester-") as folder:
        if (path / "Package.swift").is_file():
            origin = path
        else:
            archive = pathlib.Path(folder) / "app.tar"
            run("git", "-C", ROOT, "archive", "--output", archive, source, *PARTS)
            run("tar", "-xf", archive, "-C", folder)
            origin = pathlib.Path(folder)
        shutil.copy(pathlib.Path(__file__).with_name("pictures.swift"), pathlib.Path(folder) / "start.swift")
        for part in PARTS:
            # By content, not by date: git gives every file a new date.
            run("rsync", "--recursive", "--links", "--perms", "--checksum", "--delete", "--exclude", "/FoglioTests/main.swift", origin / part, APP)
        run("rsync", "--checksum", pathlib.Path(folder) / "start.swift", APP / "Tests" / "FoglioTests" / "main.swift")


def build():
    script = APP / "scripts" / "swiftpm.sh"
    run(script, "dev", "build", "--product", "FoglioTests")
    return pathlib.Path(run(script, "dev", "build", "--show-bin-path").splitlines()[-1]) / "FoglioTests"


def take(person, team, program, folder, tickets=None):
    """The app's library and settings are removed here, because an app that fails cannot do it."""
    folder.mkdir(parents=True, exist_ok=True)
    for old in folder.glob("*.png"):
        old.unlink()
    env = {**os.environ, "TESTER_PORT": str(person.port), "TESTER_KEY": person.key, "TESTER_TEAM": team, "TESTER_OUTPUT": str(folder)}
    if tickets:
        env["TESTER_TICKETS"] = tickets
    with tempfile.TemporaryDirectory(prefix="foglio-tester-", ignore_cleanup_errors=True) as temporary:
        env["TESTER_TEMPORARY"] = temporary
        try:
            done = subprocess.run([program], env=env, cwd=APP, capture_output=True, text=True, timeout=120)
        except subprocess.TimeoutExpired:
            raise Problem("The app took more than two minutes to take its pictures.") from None
    if done.returncode:
        raise Problem(f"No pictures for {person.name}. {done.stderr.strip()[-1500:]}")
    return sorted(folder.glob("*.png"))


def tasks_on_server(person, team):
    server = Mac(person, team)
    if (reply := server.sync()) is not None:
        raise Problem(f"{person.name} cannot sync: {reply}")
    return {id: item for id, item in server.items.items() if item["kind"] == "task"}


def differences(tasks, after, ticket_key, folder):
    """`tasks` is the server before the app opened. An app that loses a value also sends the loss
    to the server, so comparing with the server afterwards would find nothing."""
    held = {task["id"].lower(): task for task in json.loads((folder / "app.json").read_text())}
    found = [f"The app misses \"{tasks[id]['title']}\"" for id in tasks.keys() - held.keys()]
    found += [f"The app shows \"{held[id]['title']}\", which the server does not have" for id in held.keys() - tasks.keys()]
    for id in tasks.keys() & held.keys():
        want, got = tasks[id], held[id]
        if got["ticket"] != f"{ticket_key}-{want['ticketNumber']}":
            found.append(f"\"{want['title']}\" is {got['ticket']} in the app and {ticket_key}-{want['ticketNumber']} on the server")
        for field in ("title", "description", "statusId", "type", "priority", "project", "labels", "dueAt", "estimate", "parentId", "blockedBy"):
            if comparable(got.get(field)) != comparable(want[field]):
                found.append(f"{got['ticket']} has {field} {got.get(field)!r} in the app and {want[field]!r} on the server")
    found += [f"Only opening the app changed \"{item['title']}\" on the server" for id, item in tasks.items() if after.get(id) != item]
    return sorted(found)


def comparable(value):
    if isinstance(value, list):
        return sorted(map(comparable, value))
    if not isinstance(value, str):
        return value
    try:
        # The app keeps whole seconds.
        return int(datetime.datetime.fromisoformat(value).timestamp())
    except ValueError:
        return value.lower() if len(value) == 36 and value.count("-") == 4 else value


def need_mac():
    if platform.system() != "Darwin":
        raise Problem("Pictures need a Mac. The other commands work here.")
