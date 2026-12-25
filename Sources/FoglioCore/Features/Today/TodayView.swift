import SwiftUI

/// The day at a glance: the next meeting, work that needs attention and
/// recent notes. Teams have no calendar, so they see upcoming due dates.
struct TodayView: View {
    @Bindable var state: AppState
    let store: Store
    let calendar: CalendarSource
    let teamActive: Bool
    @State private var selected: DayEvent?
    private var theme: Theme { state.theme }
    private var actions: EventActions {
        EventActions(open: { selected = $0 }, takeNotes: { state.takeNotes(on: $0, in: store) }, addFollowUp: { state.addFollowUp(for: $0, in: store) })
    }
    private var hasCalendar: Bool { !teamActive && !calendar.needsSetup }

    var body: some View {
        // Keeps the current time, relative labels and date right while open.
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let summary = TodaySummary(tasks: store.manuallyOrderedTasks, category: { store.status(for: $0).category })
            let events = hasCalendar ? calendar.events(on: context.date).sorted { $0.start < $1.start } : []
            GeometryReader { geometry in
                let wide = geometry.size.width >= 820
                let column = min(geometry.size.width - (wide ? Theme.scaled(276) : 0), 860) - 2 * Theme.Size.gutter
                HStack(spacing: 0) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 28) {
                            if let next = events.first(where: { $0.end > context.date }) {
                                NextMeeting(event: next, mark: calendar.mark(for: next.calendar), actions: actions)
                            }
                            if store.tasks.isEmpty && store.notes.isEmpty { empty } else {
                                focus(summary, namesProjects: column >= Theme.scaled(600))
                                recentNotes(columns: geometry.size.width >= 620 ? 3 : 2)
                            }
                            if !wide { side(summary, events, now: context.date) }
                        }.padding(.horizontal, Theme.Size.gutter).padding(.vertical, 24)
                            .frame(maxWidth: 860, alignment: .leading).frame(maxWidth: .infinity)
                    }
                    if wide {
                        ColumnLine()
                        ScrollView { side(summary, events, now: context.date).padding(.horizontal, Theme.Size.gutter).padding(.vertical, 24) }
                            .frame(width: Theme.scaled(276))
                            // A shape, for the same reason as ColumnLine.
                            .background { Rectangle().fill(theme.track).accessibilityHidden(true) }
                    }
                }
            }
            .pageBar(theme) {
                PageHeader(context.date.formatted(.dateTime.weekday(.wide).day().month(.wide)), subtitle: summary.line(meetings: hasCalendar ? events.count : nil)) {
                    Button("Quick note") { state.openQuickNote(in: store) }.buttonStyle(.secondaryAction)
                    Button { state.createTask(in: store) } label: { Label("New task", icon: .plus) }.buttonStyle(.primaryAction)
                }.overlay(alignment: .bottom) { PageLine() }
            }
            // Calendar may have been left on other dates, or a new week has begun.
            .task(id: hasCalendar ? CalendarSource.week(containing: context.date).start : nil) {
                if hasCalendar, !calendar.range.contains(Date()) { await calendar.refresh() }
            }
        }
        .sidePanel(item: selected) { event in
            EventDetailPanel(event: event, mark: calendar.mark(for: event.calendar), actions: actions) { selected = nil }
        }
        .background(theme.page).tint(theme.accentDeep)
    }

    // MARK: - Focus

    private func focus(_ summary: TodaySummary, namesProjects: Bool) -> some View {
        let groups = summary.focusGroups(limit: 10)
        return VStack(alignment: .leading, spacing: 10) {
            title("Focus", count: summary.focus.count) { link("All tasks") { state.taskProject = nil; state.section = .tasks } }
            VStack(alignment: .leading, spacing: 0) {
                if summary.focus.isEmpty {
                    Text("Nothing is due today or in progress.").font(Theme.font(.body)).foregroundStyle(theme.muted).padding(14)
                }
                ForEach(groups, id: \.reason) { group in
                    if group.reason != groups.first?.reason { hairline }
                    Text(group.reason.rawValue).font(Theme.font(.label, .medium)).foregroundStyle(theme.muted)
                        .padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: Theme.scaled(30), alignment: .leading)
                        .background(theme.track).accessibilityAddTraits(.isHeader)
                    hairline
                    ForEach(group.tasks) { task in
                        row(task, namesProject: namesProjects, pressing: group.reason != .started).transition(.opacity)
                        if task.id != group.tasks.last?.id { hairline.padding(.horizontal, 14) }
                    }
                }
                if summary.focus.count > 10 {
                    hairline
                    Text("\(summary.focus.count - 10) more in Tasks").font(Theme.font(.label)).foregroundStyle(theme.muted)
                        .padding(.horizontal, 14).padding(.vertical, 10)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).todayCard(theme)
        }
    }

    private var hairline: some View { Rectangle().fill(theme.lineSoft).frame(height: 1).accessibilityHidden(true) }

    private func row(_ task: TaskItem, namesProject: Bool, pressing: Bool) -> some View {
        HStack(spacing: 4) {
            Button { Motion.perform { store.setDone(taskId: task.id, done: true) } } label: {
                StatusMark(status: store.status(for: task)).frame(width: Theme.Size.control, height: Theme.Size.listRow)
            }.buttonStyle(.flat).help("Mark as done").accessibilityLabel("Mark \(task.label) as done")
            Button { state.openTask(task) } label: {
                HStack(spacing: 10) {
                    TypeMark(kind: task.kind)
                    Text(task.ticketID).font(Theme.font(.label)).monospacedDigit().foregroundStyle(theme.muted)
                        .frame(minWidth: Theme.scaled(48), alignment: .leading).fixedSize()
                    Text(task.label).font(Theme.font(.body, .medium)).foregroundStyle(theme.text).lineLimit(1).layoutPriority(1)
                    Spacer(minLength: 8)
                    if let name = task.assignee, !name.isEmpty { AssigneeMark(name: name) }
                    ZStack(alignment: .leading) {
                        if let project = task.project, !project.isEmpty {
                            ProjectLabel(name: project, store: store, showsName: namesProject)
                        }
                    }.frame(width: Theme.scaled(namesProject ? 120 : 18), alignment: .leading)
                    PriorityMark(priority: task.taskPriority)
                    DueLabel(task: task).padding(.horizontal, 7).frame(height: Theme.scaled(22))
                        .background(pressing ? theme.attention.opacity(0.11) : .clear, in: RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous))
                        .frame(width: Theme.scaled(62), alignment: .trailing)
                }.frame(height: Theme.Size.listRow)
            }.buttonStyle(.flat).help("Open task")
        }
        .padding(.trailing, 8).hoverHighlight(theme, cornerRadius: Theme.Radius.control).padding(.horizontal, 6)
    }

    // MARK: - Notes

    @ViewBuilder private func recentNotes(columns: Int) -> some View {
        let notes = store.notes.sorted { $0.updatedAt > $1.updatedAt }.prefix(columns)
        if !notes.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                title("Recent notes") { link("All notes") { state.section = .notes } }
                // Fixed columns, so a single note keeps the size of a card.
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: columns), spacing: 10) {
                    ForEach(Array(notes)) { note in
                        Button { state.openNote(note) } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(origin(note)).font(Theme.font(.caption)).monospacedDigit().foregroundStyle(theme.muted).lineLimit(1)
                                    .padding(.bottom, 2)
                                Text(note.displayTitle).font(Theme.font(.document, .semibold))
                                    .foregroundStyle(theme.text).lineLimit(1)
                                Text(note.snippet).font(Theme.font(.label)).foregroundStyle(theme.muted)
                                    .lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
                            }
                            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                            .hoverHighlight(theme).todayCard(theme)
                        }.buttonStyle(.flat).accessibilityLabel("\(note.displayTitle), \(origin(note)), \(note.snippet)")
                    }
                }
            }
        }
    }

    private func origin(_ note: Note) -> String {
        "\(note.folder.label) · \(Calendar.current.isDateInToday(note.updatedAt) ? Clock.hhmm(note.updatedAt) : note.updatedAt.formatted(.dateTime.day().month(.abbreviated)))"
    }

    private var empty: some View {
        EmptyMessage("Nothing here yet", teamActive ? "Tasks that need attention and recent notes appear here." : "Tasks that need attention and recent notes appear here. Both are saved on this Mac.") {
            HStack(spacing: 8) {
                Button("Write a note") { state.openQuickNote(in: store) }.buttonStyle(.secondaryAction)
                Button("Add a task") { state.createTask(in: store) }.buttonStyle(.secondaryAction)
            }
        }.padding(.vertical, 56)
    }

    // MARK: - Side column

    @ViewBuilder private func side(_ summary: TodaySummary, _ events: [DayEvent], now: Date) -> some View {
        VStack(alignment: .leading, spacing: 24) {
            if hasCalendar {
                VStack(alignment: .leading, spacing: 6) {
                    title("Schedule") {
                        link("Calendar") { state.section = .calendar }
                    }
                    if events.isEmpty { Text("No meetings today.").font(Theme.font(.body)).foregroundStyle(theme.muted) }
                    TodaySchedule(events: events, now: now, mark: { calendar.mark(for: $0.calendar) }, actions: actions)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                title("Upcoming") { EmptyView() }
                if summary.upcoming.isEmpty {
                    Text("Nothing else is due in the next two weeks.").font(Theme.font(.body)).foregroundStyle(theme.muted)
                }
                ForEach(summary.upcoming, id: \.day) { group in
                    Text(Calendar.current.isDateInTomorrow(group.day) ? "Tomorrow" : group.day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
                        .font(Theme.font(.label)).foregroundStyle(theme.muted).padding(.top, 8)
                    ForEach(group.tasks) { task in
                        Button { state.openTask(task) } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                StatusMark(status: store.status(for: task))
                                Text(task.label).font(Theme.font(.body)).foregroundStyle(theme.text)
                                    .lineLimit(2).multilineTextAlignment(.leading)
                                Spacer(minLength: 0)
                            }.padding(.vertical, 5).hoverHighlight(theme, cornerRadius: Theme.Radius.small)
                        }.buttonStyle(.flat).help("Open \(task.ticketID)")
                    }
                }
            }
            if !teamActive && !hasCalendar {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Connect a calendar to see today’s meetings here.").font(Theme.font(.body)).foregroundStyle(theme.muted)
                    Button("Set up calendar") { state.section = .calendar }.buttonStyle(.secondaryAction)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func link(_ text: String, _ action: @escaping () -> Void) -> some View {
        Button(text, action: action).buttonStyle(.flat).font(Theme.font(.label, .medium)).foregroundStyle(theme.accentDeep)
    }

    private func title<Trailing: View>(_ text: String, count: Int = 0, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 7) {
            Text(text).font(Theme.font(.heading, .semibold)).foregroundStyle(theme.text).accessibilityAddTraits(.isHeader)
            if count > 0 { Text("\(count)").font(Theme.font(.label)).monospacedDigit().foregroundStyle(theme.muted).contentTransition(.numericText()) }
            Spacer()
            trailing()
        }.frame(minHeight: Theme.scaled(28))
    }
}
