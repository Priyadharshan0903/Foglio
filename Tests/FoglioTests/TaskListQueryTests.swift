import Foundation
@testable import FoglioCore

@MainActor
func taskGroupingTests() {
    Check.suite("Board rows — grouping and moving between them") {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("foglio-rows-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = Store(root: root); store.load()
        let story = TaskItem(label: "Story", assignee: "Mira", type: .story), other = TaskItem(label: "Other story", type: .story)
        let sub = TaskItem(label: "Sub", priority: .high, assignee: "Jonah", parentID: story.id), bug = TaskItem(label: "Bug", type: .bug)
        for task in [story, other, sub, bug] { store.addTask(task) }
        let tasks = store.manuallyOrderedTasks
        @MainActor func current(_ task: TaskItem) -> TaskItem { store.tasks.first { $0.id == task.id }! }
        Check.equal(TaskGrouping.assignee.groups(of: tasks, among: tasks).map(\.value), [.person(.name("Jonah")), .person(.name("Mira")), .person(.nobody)], "unassigned comes last")
        Check.equal(TaskGrouping.priority.groups(of: tasks, among: tasks).map(\.value), [.priority(.high), .priority(.none)], "only priorities in use")
        let rows = TaskGrouping.story.groups(of: tasks, among: tasks)
        Check.equal(rows.map(\.value), [.story(story.id), .story(nil)], "a story with sub-items is a row")
        Check.equal(rows.last?.tasks.map(\.label), ["Bug", "Other story"], "everything else comes last, without that story")
        Check.equal(TaskGrouping.story.groups(of: [sub], among: tasks).map(\.value), [.story(story.id)], "a filtered-out story still names its row")

        try! store.moveCard(sub.id, to: "in_progress", group: .person(.nobody), relativeTo: nil, after: false)
        Check.expect(current(sub).assignee == nil && store.status(for: current(sub)).id == "in_progress", "a drop sets the status and the row's value")
        try! store.moveCard(sub.id, to: "todo", group: .story(other.id), relativeTo: bug.id, after: false)
        Check.equal(current(sub).parentID, other.id, "a sub-item can move to another story")
        let before = store.tasks, order = store.manuallyOrderedTasks.map(\.id)
        do { try store.moveCard(story.id, to: "done", group: .story(other.id), relativeTo: nil, after: false); Check.expect(false, "a story cannot move into a story") }
        catch { Check.expect(store.tasks == before && store.manuallyOrderedTasks.map(\.id) == order, "a refused drop changes nothing") }
        try! store.moveCard(bug.id, to: "done", group: nil, relativeTo: nil, after: false)
        Check.expect(current(bug).done && current(bug).assignee == nil, "without rows only the status changes")
    }
}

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
        Check.equal(found { $0.people = [.name("Mira"), .nobody] }, ["Story", "Bug", "Loose"], "several people, and unassigned tasks")
        Check.equal(found { $0.stories = [story.id] }, ["Story", "Sub-bug"], "a story brings its sub-items")
        Check.equal(found { $0.kinds = [.bug, .subBug]; $0.people = [.name("Mira")] }, ["Bug"], "different filters narrow each other")
        Check.equal(found { $0.priorities = [.high]; $0.kinds = [.subBug] }, ["Sub-bug"], "priority and type")
        Check.equal(TaskFilter.people(in: tasks), [.name("Mira"), .name("Jonah"), .nobody], "the busiest people come first and unassigned last")
        let tied = ["Zoe", "Élodie", "alice"].map { TaskItem(label: $0, assignee: $0) }
        Check.equal(TaskFilter.people(in: tied), [.name("alice"), .name("Élodie"), .name("Zoe")], "equally busy people are alphabetical")
        var stale = TaskFilter(); stale.people = [.name("Mira"), .name("Nobody")]; stale.stories = [story.id, UUID()]
        stale.prune(to: tasks)
        Check.expect(stale.people == [.name("Mira")] && stale.stories == [story.id], "choices still offered are kept")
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

func boardLayoutTests() {
    Check.suite("Board — lanes and the add button share the width") {
        let gap: CGFloat = 12, least = Theme.scaled(236)
        for lanes in [4, 6] {
            let tight = CGFloat(lanes) * (least + gap) + Theme.Size.control
            for width in [tight, tight + 20, tight + 400] {
                let lane = BoardLayout.laneWidth(in: width, lanes: lanes, gap: gap)
                Check.expect(lane >= least && CGFloat(lanes) * (lane + gap) + Theme.Size.control <= width, "\(lanes) lanes and the add button fit in \(Int(width)) points")
            }
            let bare = CGFloat(lanes) * least + CGFloat(lanes - 1) * gap
            for (width, shown) in [(tight - 1, lanes), (bare - 1, lanes - 1)] {
                let lane = BoardLayout.laneWidth(in: width, lanes: lanes, gap: gap)
                Check.expect(lane >= least, "lanes that do not fit keep their width and scroll")
                Check.expect(abs((lane + gap) * CGFloat(shown) - gap - width) < 1, "a scrolling board ends on a whole lane")
            }
        }
        Check.equal(BoardLayout.laneWidth(in: 100, lanes: 0, gap: gap), least, "a board without lanes has a usable width")
        Check.equal(BoardLayout.laneWidth(in: 100, lanes: 1, gap: gap), least, "a single lane never shrinks in a narrow window")
    }
}
