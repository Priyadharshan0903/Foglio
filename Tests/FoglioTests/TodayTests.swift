import Foundation
@testable import FoglioCore

@MainActor
func todayTests() {
    let calendar = Calendar.current
    let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 15))!
    func due(_ days: Int) -> Date { calendar.date(byAdding: .day, value: days, to: calendar.startOfDay(for: now))! }

    Check.suite("Today — focus, counts and upcoming work") {
        let tasks = [
            TaskItem(label: "Started", workflow: .inProgress, priority: .urgent),
            TaskItem(label: "Due today", priority: .low, dueDate: due(0)),
            TaskItem(label: "Overdue", dueDate: due(-3)),
            TaskItem(label: "Finished", done: true, dueDate: due(0)),
            TaskItem(label: "Tomorrow", dueDate: due(1)),
            TaskItem(label: "Far away", dueDate: due(40)),
            TaskItem(label: "Undated")
        ]
        let summary = TodaySummary(tasks: tasks, category: \.workflowStatus, now: now)
        Check.equal(summary.focus.map(\.label), ["Overdue", "Due today", "Started"], "overdue, then today, then started work")
        Check.equal(summary.upcoming.flatMap(\.tasks).map(\.label), ["Tomorrow"], "upcoming covers two weeks and skips today")
        Check.equal(summary.line(meetings: 1), "1 meeting · 1 overdue · 1 due today · 1 in progress", "summary line counts open work")
        Check.equal(TodaySummary(tasks: [], category: \.workflowStatus, now: now).line(meetings: nil),
                    "0 due today · 0 in progress", "teams leave meetings out")
    }

    Check.suite("Title bar — double-click follows the system setting") {
        Check.equal(TitleBarArea.DoubleClick(preference: nil), .zoom, "zoom is the default")
        Check.equal(TitleBarArea.DoubleClick(preference: "Maximize"), .zoom, "maximize zooms")
        Check.equal(TitleBarArea.DoubleClick(preference: "Minimize"), .minimize, "minimize is respected")
        Check.equal(TitleBarArea.DoubleClick(preference: "None"), .nothing, "no action is respected")
    }

    Check.suite("Today — tasks open, delete and undo from any page") {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("foglio-today-\(UUID())")
        let suite = "FoglioToday-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
        let store = Store(root: root); store.load()
        let state = AppState(defaults: defaults)
        Check.equal(state.section, .today, "the app opens on Today")
        store.addTask(TaskItem(label: "Keep my ID", lane: store.defaultLane, project: "Studio"))
        let task = store.tasks.first { $0.label == "Keep my ID" }!
        state.deleteTask(task, in: store)
        Check.expect(!store.tasks.contains { $0.id == task.id } && state.deletedTask?.id == task.id, "deleting keeps an undo copy")
        store.addTask(state.deletedTask!)
        Check.equal(store.tasks.first { $0.id == task.id }?.ticketID, task.ticketID, "undo restores the same ticket")
        state.taskProject = "Studio"
        state.createTask(in: store)
        Check.expect(state.taskEdit?.task.project == nil, "a task created from Today ignores the Tasks filter")
        state.section = .tasks; state.createTask(in: store)
        Check.equal(state.taskEdit?.task.project, "Studio", "a task created in a project joins it")
        state.sidebarVisible = false; state.sidebarWidth = 310
        let reopened = AppState(defaults: defaults)
        Check.expect(!reopened.sidebarVisible && reopened.sidebarWidth == 310, "the sidebar keeps its width and visibility")
        defaults.set(4000.0, forKey: "sidebarWidth")
        Check.equal(AppState(defaults: defaults).sidebarWidth, AppState.sidebarWidths.max, "a saved width stays within limits")
        state.resetForWorkspace(teamID: UUID())
        Check.expect(state.taskEdit == nil && state.deletedTask == nil && state.taskProject == nil,
                     "switching workspace drops task state from the previous one")
    }
}
