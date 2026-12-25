import SwiftUI

/// The day at a glance: the next meeting, work that needs attention and
/// recent notes. Teams have no calendar, so they see upcoming due dates.
struct TodayView: View {
    @Bindable var state: AppState
    let store: Store
    let calendar: CalendarSource
    let teamActive: Bool
    private var theme: Theme { state.theme }
    private var hasCalendar: Bool { !teamActive && !calendar.needsSetup }

    var body: some View {
        // Keeps the current time, relative labels and date right while open.
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let summary = TodaySummary(tasks: store.manuallyOrderedTasks, category: { store.status(for: $0).category })
            let events = hasCalendar ? calendar.events(on: context.date).sorted { $0.start < $1.start } : []
            VStack(spacing: 0) {
                PageHeader(context.date.formatted(.dateTime.weekday(.wide).day().month(.wide)), subtitle: summary.line(meetings: hasCalendar ? events.count : nil)) {
                    Button("Quick note") { state.openQuickNote(in: store) }.buttonStyle(.secondaryAction)
                    Button { state.createTask(in: store) } label: { Label("New task", icon: .plus) }.buttonStyle(.primaryAction)
                }.overlay(alignment: .bottom) { PageLine() }
                GeometryReader { geometry in
                    let wide = geometry.size.width >= 820
                    let column = min(geometry.size.width - (wide ? Theme.scaled(276) : 0), 860) - 2 * Theme.Size.gutter
                    HStack(spacing: 0) {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 28) {
                                if let next = events.first(where: { $0.end > context.date }) { meeting(next) }
                                if store.tasks.isEmpty && store.notes.isEmpty { empty } else {
                                    focus(summary, namesProjects: column >= Theme.scaled(600))
                                    recentNotes(columns: geometry.size.width >= 620 ? 3 : 2)
                                }
                                if !wide { side(summary, events, now: context.date) }
                            }.padding(.horizontal, Theme.Size.gutter).padding(.vertical, 24)
                                .frame(maxWidth: 860, alignment: .leading).frame(maxWidth: .infinity)
                        }
                        if wide {
                            Divider().overlay(theme.line)
                            ScrollView { side(summary, events, now: context.date).padding(18) }.frame(width: Theme.scaled(276))
                        }
                    }
                }
            }
            // Calendar may have been left on other dates, or a new week has begun.
            .task(id: hasCalendar ? CalendarSource.week(containing: context.date).start : nil) {
                if hasCalendar, !calendar.range.contains(Date()) { await calendar.refresh() }
            }
        }
        .background(theme.page).tint(theme.accentDeep)
    }

    // MARK: - Next meeting

    private func meeting(_ event: DayEvent) -> some View {
        HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .leading, spacing: 3) {
                Text(Clock.hhmm(event.start)).font(Theme.font(.title, .semibold)).monospacedDigit().foregroundStyle(theme.text)
                Text(DayEvent.span(Int(event.end.timeIntervalSince(event.start) / 60)))
                    .font(Theme.font(.label)).foregroundStyle(theme.muted)
            }.frame(width: Theme.scaled(70), alignment: .leading)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(event.title).font(Theme.font(.heading, .semibold)).foregroundStyle(theme.text).lineLimit(2)
                    Spacer(minLength: 12)
                    Text(event.relative).font(Theme.font(.label, .medium)).foregroundStyle(theme.attention).fixedSize()
                }
                Text(event.attendees.isEmpty ? event.location : event.attendees.prefix(4).joined(separator: ", "))
                    .font(Theme.font(.body)).foregroundStyle(theme.muted).lineLimit(1)
                HStack(spacing: 8) {
                    if let url = event.joinURL {
                        Button { NSWorkspace.shared.open(url) } label: { Label("Join", icon: .video) }
                            .buttonStyle(.primaryAction)
                    }
                    Button("Take notes") { state.takeNotes(on: event, in: store) }.buttonStyle(.secondaryAction)
                    Button("Add follow-up") { state.addFollowUp(for: event, in: store) }.buttonStyle(.secondaryAction)
                }.padding(.top, 11)
            }
        }
        .padding(16).background(theme.card, in: RoundedRectangle(cornerRadius: Theme.Radius.card))
        .overlay { RoundedRectangle(cornerRadius: Theme.Radius.card).strokeBorder(theme.line) }
    }

    // MARK: - Focus

    private func focus(_ summary: TodaySummary, namesProjects: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            title("Focus", count: summary.focus.count) { link("All tasks") { state.taskProject = nil; state.section = .tasks } }
            if summary.focus.isEmpty {
                Text("Nothing is due today or in progress.").font(Theme.font(.body)).foregroundStyle(theme.muted).padding(.vertical, 8)
            }
            ForEach(summary.focusGroups(limit: 10), id: \.reason) { group in
                Text(group.reason.rawValue).font(Theme.font(.label)).foregroundStyle(theme.muted)
                    .padding(.top, 8).accessibilityAddTraits(.isHeader)
                ForEach(group.tasks) { task in row(task, namesProject: namesProjects).transition(.opacity) }
            }
            if summary.focus.count > 10 {
                Text("\(summary.focus.count - 10) more in Tasks").font(Theme.font(.label)).foregroundStyle(theme.muted).padding(.vertical, 8)
            }
        }
    }

    private func row(_ task: TaskItem, namesProject: Bool) -> some View {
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
                    DueLabel(task: task).frame(width: Theme.scaled(46), alignment: .trailing)
                }.frame(height: Theme.Size.listRow)
            }.buttonStyle(.flat).help("Open task")
        }
        .padding(.trailing, 8).hoverHighlight(theme, cornerRadius: Theme.Radius.control)
        .overlay(alignment: .bottom) { Rectangle().fill(theme.lineSoft).frame(height: 1) }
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
                            VStack(alignment: .leading, spacing: 5) {
                                Text(note.displayTitle).font(Theme.font(.body, .semibold))
                                    .foregroundStyle(theme.text).lineLimit(1)
                                Text(note.snippet).font(Theme.font(.label)).foregroundStyle(theme.muted)
                                    .lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
                                Text("\(note.folder.label) · \(Calendar.current.isDateInToday(note.updatedAt) ? Clock.hhmm(note.updatedAt) : note.updatedAt.formatted(.dateTime.day().month(.abbreviated)))")
                                    .font(Theme.font(.caption)).foregroundStyle(theme.muted).lineLimit(1).padding(.top, 5)
                            }
                            .padding(13).frame(maxWidth: .infinity, alignment: .leading)
                            .background(theme.card, in: RoundedRectangle(cornerRadius: Theme.Radius.card))
                            .overlay { RoundedRectangle(cornerRadius: Theme.Radius.card).strokeBorder(theme.line) }
                            .hoverHighlight(theme)
                        }.buttonStyle(.flat)
                    }
                }
            }
        }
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
                    ForEach(events) { event in schedule(event, now: now) }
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

    private func schedule(_ event: DayEvent, now: Date) -> some View {
        let current = event.start <= now && event.end > now
        return Button { state.selectedEventId = event.id; state.section = .calendar } label: {
            HStack(alignment: .top, spacing: 10) {
                Text(Clock.hhmm(event.start)).font(Theme.font(.label)).monospacedDigit().foregroundStyle(theme.muted)
                    .frame(width: Theme.scaled(36), alignment: .leading)
                RoundedRectangle(cornerRadius: 1).fill(current ? theme.attention : theme.line).frame(width: 2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(event.title).font(Theme.font(.body, .medium)).foregroundStyle(theme.text).lineLimit(2).multilineTextAlignment(.leading)
                    Text(DayEvent.span(Int(event.end.timeIntervalSince(event.start) / 60)))
                        .font(Theme.font(.label)).foregroundStyle(theme.muted)
                }
                Spacer(minLength: 0)
            }.padding(.vertical, 6).fixedSize(horizontal: false, vertical: true)
                .opacity(event.end <= now ? 0.55 : 1).hoverHighlight(theme, cornerRadius: Theme.Radius.small)
        }.buttonStyle(.flat).help("Show in Calendar")
    }

    private func link(_ text: String, _ action: @escaping () -> Void) -> some View {
        Button(text, action: action).buttonStyle(.flat).font(Theme.font(.label, .medium)).foregroundStyle(theme.accentDeep)
    }

    private func title<Trailing: View>(_ text: String, count: Int = 0, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 7) {
            Text(text).font(Theme.font(.body, .semibold)).foregroundStyle(theme.text).accessibilityAddTraits(.isHeader)
            if count > 0 { Text("\(count)").font(Theme.font(.label)).monospacedDigit().foregroundStyle(theme.muted).contentTransition(.numericText()) }
            Spacer()
            trailing()
        }.frame(minHeight: Theme.scaled(28))
    }
}
