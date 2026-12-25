import AppKit
import SwiftUI
@testable import FoglioCore

/// Optional native snapshots of the task redesign with isolated fictional data.
@MainActor
func renderTaskPreviewsIfRequested() {
    guard let path = ProcessInfo.processInfo.environment["FOGLIO_TASK_PREVIEWS"] else { return }
    Typo.registerBundledFonts()
    let output = URL(fileURLWithPath: path)
    try! FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("foglio-task-preview-\(UUID())")
    let suite = "FoglioTaskPreview-\(UUID())"
    let defaults = UserDefaults(suiteName: suite)!
    defer { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
    let store = Store(root: root); store.load()
    let state = AppState(defaults: defaults); state.section = .tasks; state.themeMode = .dark
    let calendar = CalendarSource(defaults: defaults, cacheRoot: root.appendingPathComponent("calendar"))
    let list = store.addLane(named: "Studio")!
    func capture(_ host: NSView, name: String, after delay: TimeInterval) {
        host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(delay)); host.layoutSubtreeIfNeeded()
        if let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try! bitmap.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(name + ".png"))
        }
    }
    func render<Content: View>(_ name: String, width: CGFloat, height: CGFloat, content: Content) {
        let host = NSHostingView(rootView: content)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        capture(host, name: name, after: 0.3)
        window.close()
    }
    state.themeMode = .dark
    render("board-empty", width: 1280, height: 800,
           content: MainWindowView(state: state, store: store, calendar: calendar))
    render("board-compact", width: 740, height: 640, content: TasksView(state: state, store: store))
    let review = try! store.addStatus(name: "In review", category: .inProgress)
    let parent = TaskItem(label: "Launch the studio collection", lane: list, meta: "Bring the first collection together with a clear story and a thoughtful release.", workflow: .inProgress, priority: .high, project: "Studio launch", assignee: "Me", labels: ["Release", "Design"], dueDate: Date(timeIntervalSince1970: 1791849600), estimate: 5)
    store.addTask(parent)
    for (title, status, priority) in [
        ("Gather references for the next collection", TaskWorkflow.backlog, TaskPriority.low),
        ("Design the welcome page", .todo, .high),
        ("Write the release announcement", .todo, .normal),
        ("Review the first sketches", .inProgress, .urgent),
        ("Refine the launch checklist", .done, .normal)
    ] {
        let task = TaskItem(label: title, lane: list, meta: "Keep the next step clear. Make room for the details that matter.", priority: priority, project: "Studio launch", labels: ["Release"], estimate: 3, parentID: parent.id)
        store.addTask(task); store.setWorkflow(taskId: task.id, status: status)
        if title.hasPrefix("Review") { store.setStatus(taskId: task.id, statusID: review.id) }
    }
    var updated = store.tasks.first { $0.id == parent.id }!
    updated.blockedBy = [store.tasks.first { $0.label.hasPrefix("Review") }!.id]; store.update(updated)
    for mode in [ThemeMode.dark, .light] {
        let theme = mode.theme
        render("new-" + mode.rawValue, width: 1040, height: 740,
               content: TaskDetailEditor(task: TaskItem(label: "", lane: list), isNew: true,
                                         store: store, theme: theme, onClose: {}, onDelete: {}).environment(\.theme, theme).background(theme.raised))
        var example = updated
        example.meta = """
        ## Verify the new collection
        The first page should show the newest pieces.

        ```swift
        let collection = pieces.sorted { $0.date > $1.date }
        for piece in collection.prefix(3) {
            print(piece.title)
        }
        ```

        - [ ] Check the order of the first three items
        """
        render("code-" + mode.rawValue, width: 1040, height: 740,
               content: TaskDetailEditor(task: example, isNew: false, store: store, theme: theme, onClose: {}, onDelete: {}).environment(\.theme, theme).background(theme.raised))
        render("dropdown-" + mode.rawValue, width: 600, height: 330, content:
            HStack(spacing: 20) {
                DropdownPanel(title: "Status", theme: theme, search: "Find status", options: store.statuses.map { status in
                    DropdownOption(status.name, status.symbol, selected: status.id == review.id) {}
                }, close: {})
                DropdownPanel(title: "Labels", theme: theme, search: "Find or add labels", multiple: true,
                              options: ["Design", "Launch", "Release", "Website"].map { label in
                    DropdownOption(label, .tag, selected: label == "Design" || label == "Release") {}
                }, close: {})
            }.frame(width: 600, height: 330).background(theme.bg))
    }
    for mode in [ThemeMode.dark, .light] {
        state.themeMode = mode
        render("board-" + mode.rawValue, width: 1840, height: 940, content: MainWindowView(state: state, store: store, calendar: calendar))
        render("board-narrow-" + mode.rawValue, width: 880, height: 720, content: TasksView(state: state, store: store))
        state.taskLayout = .list
        render("list-" + mode.rawValue, width: 880, height: 720, content: TasksView(state: state, store: store))
        state.taskLayout = .board
        render("editor-" + mode.rawValue, width: 1040, height: 740, content: TaskDetailEditor(task: updated, isNew: false, store: store, theme: mode.theme, onClose: {}, onDelete: {}).environment(\.theme, mode.theme).background(mode.theme.raised))
    }
    let cards = Store(root: root.appendingPathComponent("cards")); cards.load()
    let tasks = TaskCardPreview.fill(cards)
    for mode in ThemeMode.allCases {
        render("cards-" + mode.rawValue, width: 760, height: 560, content: TaskCardPreview(store: cards, tasks: tasks, theme: mode.theme))
    }
    render("statuses", width: 600, height: 620, content: TaskStatusManager(store: store, theme: .dark))
    let previewToday = Calendar.current.date(from: DateComponents(year: 2026, month: 10, day: 11))!
    let previewDate = Calendar.current.date(byAdding: .day, value: 3, to: previewToday)!
    for mode in ThemeMode.allCases {
        render("completion-" + mode.rawValue, width: 280, height: 340,
               content: TaskCompletionPreview(theme: mode.theme))
        render("date-picker-" + mode.rawValue, width: 292, height: 378,
               content: ThemedDateCalendar(selection: .constant(previewDate), theme: mode.theme,
                                           today: previewToday, onClose: {}))
        render("drag-feedback-" + mode.rawValue, width: 344, height: 540,
               content: TaskDragFeedbackPreview(theme: mode.theme))
    }
    // Exercise actual status-group reparenting with a mounted native view.
    // These are timed snapshots of a model-driven move, not mouse drag tests.
    state.themeMode = .dark
    let moving = store.tasks.first { $0.label == "Design the welcome page" }!
    for layout in [TaskLayout.board, .list] {
        state.taskLayout = layout
        let width: CGFloat = layout == .board ? 1840 : 880
        let host = NSHostingView(rootView: TasksView(state: state, store: store))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 720),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        capture(host, name: "completion-\(layout.rawValue)-open", after: 0.3)
        store.setStatus(taskId: moving.id, statusID: "done")
        capture(host, name: "completion-\(layout.rawValue)-moving", after: 0.14)
        capture(host, name: "completion-\(layout.rawValue)-done", after: 0.5)
        store.setStatus(taskId: moving.id, statusID: "todo")
        capture(host, name: "completion-\(layout.rawValue)-reopened", after: 0.3)
        window.close()
    }
    print("Task previews saved to \(path)")
}

/// Cards with the most and the least on them, in the narrowest lane and wider ones.
private struct TaskCardPreview: View {
    let store: Store
    let tasks: [TaskItem]
    let theme: Theme
    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            ForEach([196, 220, 280], id: \.self) { width in
                VStack(spacing: 8) {
                    ForEach(tasks) { TaskCard(task: $0, store: store, showsProject: true, shadows: true, animateCompletion: false) }
                }.frame(width: CGFloat(width))
            }
        }
        .padding(16).frame(width: 760, height: 560, alignment: .topLeading).background(theme.lane).background(theme.page).environment(\.theme, theme)
    }

    @MainActor static func fill(_ store: Store) -> [TaskItem] {
        let story = TaskItem(label: "Publish the collection with photography from every studio", lane: store.defaultLane, type: .story)
        var full = TaskItem(label: "Check that every photograph, caption and price in the printed catalogue matches the website before it goes to the printer", lane: store.defaultLane,
                            priority: .urgent, project: "Spring collection for the northern studios", assignee: "Mira Holt",
                            labels: ["Photography and captions for the catalogue", "Print"], dueDate: Clock.now(), estimate: 13, parentID: story.id)
        full.blockedBy = [story.id]
        let done = TaskItem(label: "Agree on the date", lane: store.defaultLane, done: true, priority: .low, estimate: 1)
        let tasks = [full, done, TaskItem(label: "Order paper", lane: store.defaultLane)]
        ([story] + tasks).forEach(store.addTask)
        return tasks.compactMap { task in store.tasks.first { $0.id == task.id } }
    }
}

/// Wrapped and truncated native strikes in their resting completed state.
private struct TaskCompletionPreview: View {
    let theme: Theme
    private let title = "Prepare the welcome page and review the complete studio launch checklist before sharing the collection with everyone"
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Open").font(Theme.font(.caption)).foregroundStyle(theme.muted)
            TaskTitle(task: TaskItem(label: title), theme: theme, font: Theme.font(.body, .medium), lineLimit: 3)
            Text("Done · wrapped").font(Theme.font(.caption)).foregroundStyle(theme.muted)
            TaskTitle(task: TaskItem(label: title, done: true), theme: theme, font: Theme.font(.body, .medium), lineLimit: 3)
            Text("Done · truncated").font(Theme.font(.caption)).foregroundStyle(theme.muted)
            TaskTitle(task: TaskItem(label: title, done: true), theme: theme, font: Theme.font(.body), lineLimit: 2)
        }.padding(20).frame(width: 280, height: 340, alignment: .topLeading).background(theme.surface)
    }
}

/// Actual drag decorations with simulated hover feedback and fictional cards.
/// This checks theme/placement rendering, not a live native drag session.
private struct TaskDragFeedbackPreview: View {
    let theme: Theme
    var body: some View {
        VStack(spacing: 12) {
            Text("Same-lane drag feedback").font(Theme.font(.label)).foregroundStyle(theme.muted)
            VStack(alignment: .leading, spacing: 8) {
                Label("To do", icon: .circleDot).font(Theme.font(.body, .semibold)).foregroundStyle(theme.text)
                    .frame(height: 32)
                sampleCard("FOG-12", "Prepare the welcome page")
                TaskDropPlaceholder(height: 120, theme: theme)
                sampleCard("FOG-15", "Review the launch checklist")
                Spacer(minLength: 0)
            }
            .padding(12).frame(width: 320, height: 480, alignment: .topLeading)
            .modifier(TaskColumnDropDecoration(active: true, insertionY: 177, theme: theme))
        }.frame(width: 344, height: 540).background(theme.bg)
    }
    private func sampleCard(_ ticket: String, _ title: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(ticket).font(Theme.code(.micro)).foregroundStyle(theme.muted)
            Text(title).font(Theme.font(.body, .medium)).foregroundStyle(theme.text)
            Label("Studio launch", icon: .layers).font(Theme.font(.caption)).foregroundStyle(theme.muted)
        }.padding(12).frame(maxWidth: .infinity, minHeight: 120, maxHeight: 120, alignment: .topLeading)
            .background(theme.surface).clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.line, lineWidth: 1))
    }
}
