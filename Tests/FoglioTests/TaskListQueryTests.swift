import Foundation
@testable import FoglioCore

func taskListQueryTests() {
    Check.suite("Task filter — choices widen within a kind and narrow across kinds") {
        let story = TaskItem(label: "Story", assignee: "Mira", type: .story)
        let sub = TaskItem(label: "Sub-bug", priority: .high, assignee: "Jonah", parentID: story.id, type: .bug)
        let bug = TaskItem(label: "Bug", priority: .high, assignee: "Mira", type: .bug)
        let loose = TaskItem(label: "Loose")
        let tasks = [story, sub, bug, loose]
        func found(_ change: (inout TaskFilter) -> Void) -> [String] {
            var filter = TaskFilter(); change(&filter)
            return tasks.filter(filter.matches).map(\.label)
        }
        Check.equal(found { _ in }.count, 4, "an empty filter hides nothing")
        Check.equal(found { $0.people = ["Mira", ""] }, ["Story", "Bug", "Loose"], "several people, and unassigned tasks")
        Check.equal(found { $0.stories = [story.id] }, ["Story", "Sub-bug"], "a story brings its sub-items")
        Check.equal(found { $0.kinds = [.bug, .subBug]; $0.people = ["Mira"] }, ["Bug"], "different filters narrow each other")
        Check.equal(found { $0.priorities = [.high]; $0.kinds = [.subBug] }, ["Sub-bug"], "priority and type")
        Check.equal(TaskFilter.people(in: tasks), ["Mira", "Jonah", ""], "the busiest people come first and unassigned last")
        let tied = ["Zoe", "Élodie", "alice"].map { TaskItem(label: $0, assignee: $0) }
        Check.equal(TaskFilter.people(in: tied), ["alice", "Élodie", "Zoe"], "equally busy people are alphabetical")
        var stale = TaskFilter(); stale.people = ["Mira", "Nobody"]; stale.stories = [story.id, UUID()]
        stale.prune(to: tasks)
        Check.expect(stale.people == ["Mira"] && stale.stories == [story.id], "choices still offered are kept")
        stale.prune(to: [loose])
        Check.expect(stale.isEmpty, "choices the page no longer offers are dropped")
        var chosen: Set<String> = ["Mira"]; chosen.toggle("Mira")
        Check.expect(chosen.isEmpty, "choosing again removes a choice")
    }
    Check.suite("Task lists — status, search and completion history") {
        let old = Date(timeIntervalSince1970: 100)
        let recent = Date(timeIntervalSince1970: 200)
        let open = TaskItem(label: "Write release notes", lane: .ordinary, meta: "Draft ✨", createdAt: recent)
        let completed = TaskItem(label: "Ship version one", lane: .priority, done: true, completedAt: old)
        let newer = TaskItem(label: "Ship version two", lane: .ordinary, done: true, completedAt: recent)
        let tasks = [completed, open, newer]
        Check.equal(TaskListQuery.filtered(tasks, status: .open, list: nil, search: ""), [open], "Open excludes completions")
        Check.equal(TaskListQuery.filtered(tasks, status: .completed, list: nil, search: ""), [newer, completed],
                    "Completed includes older days and sorts newest first")
        Check.equal(TaskListQuery.filtered(tasks, status: .all, list: nil, search: ""), [open, newer, completed],
                    "All keeps open tasks above completed ones")
        Check.equal(TaskListQuery.filtered(tasks, status: .all, list: .priority, search: ""), [completed], "list filter scopes results")
        Check.equal(TaskListQuery.filtered(tasks, status: .open, list: nil, search: " DRAFT "), [open], "search checks details and trims spaces")
        Check.equal(TaskListQuery.filtered(tasks, status: .all, list: .priority, search: "notes"), [], "search and list filters combine")
        Check.equal(TaskListQuery.counts(tasks, list: nil, search: ""), [.open: 1, .completed: 2, .all: 3],
                    "status counts include every task in the current scope")
        Check.equal(TaskListQuery.counts(tasks, list: .priority, search: "SHIP"), [.open: 0, .completed: 1, .all: 1],
                    "status counts respect list and search filters")
        Check.equal(TaskListQuery.counts(tasks, list: .priority, search: "notes"), [.open: 0, .completed: 0, .all: 0],
                    "an empty search result shows zero in every filter")
    }
}
