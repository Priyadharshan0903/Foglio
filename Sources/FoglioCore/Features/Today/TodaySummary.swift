import Foundation

/// What Today shows, worked out from tasks and meetings alone.
struct TodaySummary {
    enum Reason: String, CaseIterable { case overdue = "Overdue", today = "Due today", started = "In progress" }

    /// Open work that is overdue, due today or in progress, most pressing first.
    let focus: [TaskItem]
    let dueToday: Int
    let overdue: Int
    let inProgress: Int
    /// Other open tasks due in the next two weeks, grouped by day. Started work is already in focus.
    let upcoming: [(day: Date, tasks: [TaskItem])]
    private let today: Date
    private let calendar: Calendar

    init(tasks: [TaskItem], category: (TaskItem) -> TaskWorkflow, now: Date = Clock.now(), calendar: Calendar = .current) {
        let today = calendar.startOfDay(for: now)
        let limit = calendar.date(byAdding: .day, value: 14, to: today) ?? today
        let open = tasks.filter { !$0.done }
        func day(_ task: TaskItem) -> Date? { task.dueDate.map(calendar.startOfDay(for:)) }
        overdue = open.filter { day($0).map { $0 < today } ?? false }.count
        dueToday = open.filter { day($0) == today }.count
        inProgress = open.filter { category($0) == .inProgress }.count
        // Overdue and due today come first, then work already started.
        focus = TaskSort.priority.ordered(open.filter { (day($0).map { $0 <= today } ?? false) || category($0) == .inProgress })
            .enumerated().sorted { a, b in
                let left = min(day(a.element) ?? .distantFuture, calendar.date(byAdding: .day, value: 1, to: today)!)
                let right = min(day(b.element) ?? .distantFuture, calendar.date(byAdding: .day, value: 1, to: today)!)
                return left == right ? a.offset < b.offset : left < right
            }.map(\.element)
        self.today = today; self.calendar = calendar
        let ahead = open.filter { category($0) != .inProgress && (day($0).map { $0 > today && $0 <= limit } ?? false) }
        upcoming = Dictionary(grouping: ahead) { day($0)! }.sorted { $0.key < $1.key }
            .map { ($0.key, TaskSort.priority.ordered($0.value)) }
    }

    /// The first tasks in focus, under the reason each one is there.
    func focusGroups(limit: Int) -> [(reason: Reason, tasks: [TaskItem])] {
        let groups = Dictionary(grouping: focus.prefix(limit)) { task -> Reason in
            guard let due = task.dueDate.map(calendar.startOfDay(for:)), due <= today else { return .started }
            return due < today ? .overdue : .today
        }
        return Reason.allCases.compactMap { reason in groups[reason].map { (reason, $0) } }
    }

    func line(meetings: Int?) -> String {
        func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }
        var parts: [String] = []
        if let meetings { parts.append(count(meetings, "meeting", "meetings")) }
        if overdue > 0 { parts.append("\(overdue) overdue") }
        parts.append("\(dueToday) due today")
        parts.append("\(inProgress) in progress")
        return parts.joined(separator: " · ")
    }
}

extension AppState {
    /// A note titled after the meeting, ready to type into.
    @MainActor func takeNotes(on event: DayEvent, in store: Store) {
        let note = Note(title: event.title, body: Markdown.serialize([
            .h2([Clock.hhmm(event.start), event.place].compactMap { $0 }.joined(separator: " · ")), .paragraph(""),
        ]), folder: .scratch)
        store.upsert(note)
        openNote(note, startWriting: true)
    }

    @MainActor func addFollowUp(for event: DayEvent, in store: Store) {
        store.addTask(TaskItem(label: "Follow up: \(event.title)", lane: .delegate, meta: "From calendar"))
        section = .tasks
    }
}
