"""A team that looks lived in, with the kinds of text that break layouts."""

import datetime


def day(offset):
    return (datetime.datetime.now(datetime.UTC) + datetime.timedelta(days=offset)).strftime("%Y-%m-%dT09:00:00Z")


def fill(s):
    ranks = iter(f"a{n:03}" for n in range(1000))

    def add(person, title, **fields):
        return s.create(person, title, rank=next(ranks), **fields)

    invite = add(s.maya, "Invite teammates with a link", type="story", statusId="in_progress", priority=2, project="Onboarding",
                 labels=["Growth", "Design"], dueAt=day(6), estimate=8, description="People should join **without** an email.\n\n- [x] Agree on the text\n- [ ] Expire old links")
    add(s.ben, "Design the invite page", parentId=invite["id"], statusId="done", assigneeId=s.ben.id, estimate=2, labels=["Design"])
    page = add(s.ben, "Build the page that opens from the link", parentId=invite["id"], statusId="in_progress", assigneeId=s.ben.id, priority=2, estimate=3)
    add(s.maya, "The link opens twice on slow connections", type="bug", parentId=invite["id"], statusId="todo", priority=1, dueAt=day(0))
    add(s.maya, "Tell people when their link has expired", parentId=invite["id"], statusId="backlog", blockedBy=[page["id"]])
    offline = add(s.maya, "Keep working when the server cannot be reached, and send every waiting change in the right order once it is back",
                  type="story", statusId="todo", project="A project with a name that is much longer than usual", labels=[f"Label {n}" for n in range(1, 9)], estimate=21)
    add(s.ben, "Show which changes are still waiting", parentId=offline["id"], statusId="todo")
    add(s.ben, "Changes from yesterday are sent twice", type="bug", statusId="todo", priority=1, dueAt=day(-3), assigneeId=s.maya.id, labels=["Sync"])
    add(s.ben, "Donaudampfschifffahrtsgesellschaftskapitänsmützenabzeichenverordnung_v2_final", statusId="backlog", labels=["x" * 40])
    add(s.maya, "تحديث صفحة التنزيل", statusId="backlog", project="Website")
    add(s.maya, "リリースノートを書く 🚀", statusId="backlog", priority=4, dueAt=day(20))
    add(s.ben, "Pay for the domain", statusId="done", priority=3, dueAt=day(-10), project="Website")
    s.finish()
    if s.failures:
        raise RuntimeError(f"The example team could not be made: {s.failures[0]}")
