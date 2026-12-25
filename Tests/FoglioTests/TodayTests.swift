import AppKit
import SwiftUI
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
            TaskItem(label: "Started for tomorrow", workflow: .inProgress, dueDate: due(1)),
            TaskItem(label: "Far away", dueDate: due(40)),
            TaskItem(label: "Undated")
        ]
        let summary = TodaySummary(tasks: tasks, category: \.workflowStatus, now: now)
        Check.equal(summary.focus.map(\.label), ["Overdue", "Due today", "Started", "Started for tomorrow"], "overdue, then today, then started work")
        Check.equal(summary.upcoming.flatMap(\.tasks).map(\.label), ["Tomorrow"], "upcoming covers two weeks and skips today and started work")
        Check.equal(summary.focusGroups(limit: 10).map { "\($0.reason.rawValue): \($0.tasks.count)" }, ["Overdue: 1", "Due today: 1", "In progress: 2"], "focus is grouped by why a task is there")
        Check.equal(summary.focusGroups(limit: 2).map(\.reason), [.overdue, .today], "a short list keeps the most pressing work")
        Check.equal(summary.line(meetings: 1), "1 meeting · 1 overdue · 1 due today · 2 in progress", "summary line counts open work")
        Check.equal(TodaySummary(tasks: [], category: \.workflowStatus, now: now).line(meetings: nil),
                    "0 due today · 0 in progress", "teams leave meetings out")
    }

    Check.suite("Today — the timeline takes three quarters of a wide page") {
        Check.equal(TodayView.columnWidth(in: 1600), 1200, "a wide page leaves a margin on each side")
        Check.equal(TodayView.columnWidth(in: 700), 700, "a narrow page uses its whole width")
    }
    Check.suite("Today — a meeting link reads as its service") {
        func place(_ location: String) -> String? {
            DayEvent(id: "1", title: "Call", start: now, end: now, location: location, organizer: "", attendees: [], calendar: "").placeName
        }
        Check.equal(place("https://meet.google.com/abc-defg-hij"), "Google Meet", "a link alone shows the service")
        Check.equal(place("https://acme.zoom.us/j/123?pwd=x"), "Zoom", "company addresses belong to their service")
        Check.equal(place("Room 4, https://teams.microsoft.com/l/1"), "Room 4", "a room is kept without the link")
        Check.equal(place("Room 4 (Floor 2) https://meet.google.com/abc"), "Room 4 (Floor 2)", "a room keeps its own brackets")
        Check.equal(place("Building A (North) — https://teams.microsoft.com/l/1"), "Building A (North)", "the dash before a link goes with it")
        Check.equal(place("Room 4 (https://meet.google.com/abc)"), "Room 4", "brackets around the link go with it")
        Check.equal(place("https://example.com/map"), "https://example.com/map", "other links stay as written")
        Check.equal(place("No location"), nil, "a missing place is left out")
    }

    Check.suite("Timeline — dated tasks run from creation to their due date") {
        @MainActor func task(_ label: String, _ project: String?, from: Int, to: Int?) -> TaskItem {
            TaskItem(label: label, createdAt: due(from), project: project, dueDate: to.map(due))
        }
        let model = TimelineModel(tasks: [
            task("No project", nil, from: -1, to: 2), task("Later", "Studio", from: -4, to: 9),
            task("Sooner", "Studio", from: -2, to: 1), task("Old", "Archive", from: -300, to: 3),
            task("Backdated", "Archive", from: 0, to: -1), task("Undated", "Studio", from: -1, to: nil)
        ], now: now)
        Check.equal(model.groups.map(\.project), ["Archive", "Studio", ""], "projects are in order and unassigned work is last")
        Check.equal(model.groups[1].rows.map(\.task.label), ["Sooner", "Later"], "earlier due dates come first")
        Check.equal(model.undated, 1, "tasks without a due date are counted")
        let later = model.groups[1].rows[1]
        Check.expect(later.start == model.today - 4 && later.days == 14, "a bar covers both its first and last day")
        Check.expect(model.today <= 66, "very old tasks don't stretch the chart")
        Check.equal(model.groups[0].rows.first { $0.task.label == "Backdated" }?.days, 1, "a due date before creation still shows one day")
        Check.expect(model.groups.flatMap(\.rows).allSatisfy { $0.start >= 0 && $0.start + $0.days <= model.days }, "every bar fits")
        var finished = task("Finished", nil, from: -120, to: -90); finished.done = true
        let overdue = TimelineModel(tasks: [task("Overdue", nil, from: -120, to: -90), finished], now: now)
        Check.equal(overdue.groups.flatMap(\.rows).map(\.task.label), ["Overdue"], "long-overdue open work stays, old finished work does not")
        Check.expect(overdue.groups.first?.rows.first.map { $0.start == 0 && $0.days == 1 } == true, "long-overdue work sits at the left edge")
        Check.expect(TimelineModel(tasks: [], now: now).groups.isEmpty, "no tasks makes an empty timeline")
    }

    Check.suite("Today — the timeline highlights what is on, or what is next") {
        func meeting(_ id: String, _ start: Double, _ end: Double) -> DayEvent {
            DayEvent(id: id, title: id, start: now.addingTimeInterval(start * 60), end: now.addingTimeInterval(end * 60),
                     location: "", organizer: "—", attendees: [], calendar: "Studio")
        }
        let past = meeting("past", -90, -30), on = meeting("on", -10, 20), overlap = meeting("overlap", -5, 40)
        let ending = meeting("ending", -30, 0), next = meeting("next", 60, 90), later = meeting("later", 120, 150)
        Check.equal(TodayTimeline.highlighted([past, next, later], now: now), ["next"], "the next meeting when nothing is on")
        Check.equal(TodayTimeline.highlighted([past, on, overlap, next], now: now), ["on", "overlap"], "every meeting under way")
        Check.equal(TodayTimeline.highlighted([ending, meeting("starting", 0, 30), next], now: now), ["starting"], "a meeting ends as the next begins")
        Check.equal(TodayTimeline.highlighted([past], now: now), [], "nothing once the day is over")
        let day = TodayTimeline(events: [later, next, on, past], now: now)
        Check.expect(day.earlier.map(\.id) == ["past"] && day.current.map(\.id) == ["on"] && day.later.map(\.id) == ["next", "later"],
                     "the timeline puts finished meetings before the current time, then what is on, then the rest in order")
        let evening = TodayTimeline(events: [past, ending], now: now)
        Check.expect(evening.earlier.map(\.id) == ["past", "ending"] && evening.current.isEmpty && evening.later.isEmpty, "after the last meeting everything is earlier")
    }

    Check.suite("Sidebar — the agent status opens its settings page") {
        let suite = "FoglioSettingsPane-\(UUID())", defaults = UserDefaults(suiteName: suite)!
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
        let state = AppState(defaults: defaults), store = Store(root: root); store.load()
        state.requestedSettingsPane = .agents
        let view = NSHostingView(rootView: SettingsView(state: state, store: store))
        view.frame = NSRect(x: 0, y: 0, width: 900, height: 600); view.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        Check.expect(state.requestedSettingsPane == nil, "Settings takes the requested page when it opens")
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
        state.closeTask(); state.section = .tasks; state.createTask(in: store)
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
