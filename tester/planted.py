"""Bugs we put into a copy of the server on purpose, to see whether the tester finds them.

Each one changes text that must appear exactly once, so it fails loudly when the code moves on.
"""

from world import Problem

TASKS = "internal/modules/tasks/service.go"
NOTES = "internal/modules/notes/service.go"
MEMBERS = "internal/modules/orgs/service_members.go"
CHANGES = "internal/platform/changefeed/changefeed.go"
FEED = "internal/platform/changefeed/feed.go"
QUERIES = "internal/platform/database/db/"

ALL = {
    "description-overwritten": ("A late description replaces a teammate's text", TASKS,
        "if *baseVersion < current.descriptionVersion {", "if *baseVersion < 0 {"),
    "edit-applied-twice": ("A repeated edit undoes a newer one", TASKS,
        "if err != nil || replayed {\n\t\t\treturn err\n\t\t}\n\t\tif err := update(", "if err != nil || (replayed && w.Item == w.Team) {\n\t\t\treturn err\n\t\t}\n\t\tif err := update("),
    "delete-not-sent": ("Other Macs never hear that a task was deleted", TASKS,
        "\t\t\treturn changefeed.ErrItemGone\n\t\t}\n\t\treturn w.Record(ctx)", "\t\t\treturn changefeed.ErrItemGone\n\t\t}\n\t\treturn nil"),
    "circles-allowed": ("Tasks can block each other in a circle", TASKS, "if circular {", "if circular && w.Item == w.Team {"),
    "outsider-assigned": ("Anyone can be assigned, even from outside the team", TASKS, "if err == nil && !member {", "if err != nil && !member {"),
    "note-text-lost": ("A teammate's text is dropped when both edit a note", NOTES,
        "if err := keepConflictCopy(ctx, w, f); err != nil {", "if err := ctx.Err(); err != nil {"),
    "trash-skipped": ("A note is deleted for good without being in the trash", NOTES, "if !*saved.Note.Trashed {", "if saved.Note.Trashed == nil {"),
    "admin-removes-admin": ("An admin can remove another admin", MEMBERS,
        'previous == "owner" || (caller == "admin" && previous == "admin")', 'previous == "owner"'),
    "deleted-comes-back": ("A deleted task can be created again", CHANGES, "if err == nil && used {", "if err != nil && used {"),
    "page-skips-one": ("Catching up skips a change after a full page", FEED,
        "\treturn result, nil\n}", "\tif result.HasMore {\n\t\tresult.Cursor++\n\t}\n\treturn result, nil\n}"),
    "team-not-locked": ("Two edits at the same moment do not wait for each other", QUERIES + "sync.sql.go", "\nFOR NO KEY UPDATE OF t", ""),
    "completed-date-moves": ("Editing a finished task changes when it was completed", QUERIES + "tasks.sql.go",
        "THEN coalesce(t.completed_at, now()) END", "THEN now() END"),
    "member-invites": ("Any member can invite people", QUERIES + "teams.sql.go",
        "WHERE tm.team_id = $2 AND m.user_id = $3 AND m.role IN ('owner','admin')", "WHERE tm.team_id = $2 AND m.user_id = $3"),
    "invite-reused": ("An invite works more than once", QUERIES + "teams.sql.go", "i.accepted_at IS NULL AND ", ""),
}


def plant(name, folder):
    """Changes the copy in `folder`, never the repository."""
    _, file, old, new = ALL[name]
    path = folder / "server" / file
    text = path.read_text()
    if text.count(old) != 1:
        raise Problem(f"The planted bug \"{name}\" no longer fits {file}. Update it in tester/planted.py.")
    path.write_text(text.replace(old, new))
