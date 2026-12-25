import SwiftUI

/// The day as one timeline: meetings that are over, a line at the current time,
/// the meeting under way or next, the work that needs attention, the rest of
/// the day and what is due soon. Recent notes sit under the title. Teams have
/// no calendar, so they see only tasks.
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
            let events = hasCalendar ? calendar.events(on: context.date) : []
            GeometryReader { geometry in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if store.tasks.isEmpty && store.notes.isEmpty && events.isEmpty { empty } else {
                            timeline(summary, TodayTimeline(events: events, now: context.date), now: context.date,
                                     namesProjects: geometry.size.width >= Theme.scaled(720))
                        }
                        if !teamActive && !hasCalendar { calendarPrompt }
                    }
                    .padding(.horizontal, Theme.Size.gutter - 10).padding(.vertical, 16)
                    .frame(maxWidth: 900, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .pageBar(theme) {
                VStack(alignment: .leading, spacing: 0) {
                    PageHeader(context.date.formatted(.dateTime.weekday(.wide).day().month(.wide)), subtitle: summary.line(meetings: hasCalendar ? events.count : nil)) {
                        Button("Quick note") { state.openQuickNote(in: store) }.buttonStyle(.secondaryAction)
                        Button { state.createTask(in: store) } label: { Label("New task", icon: .plus) }.buttonStyle(.primaryAction)
                    }
                    recentNotes
                }.overlay(alignment: .bottom) { PageLine() }
            }
            // Calendar may have been left on other dates, or a new week has begun.
            .task(id: hasCalendar ? CalendarSource.week(containing: context.date).start : nil) {
                if hasCalendar, !calendar.range.contains(Date()) { await calendar.refresh() }
            }
        }
        .sidePanel(item: selected, width: $state.sidePanelWidth) { event in
            EventDetailPanel(event: event, mark: calendar.mark(for: event.calendar), actions: actions) { selected = nil }
        }
        .background(theme.page).tint(theme.accentDeep)
    }

    /// Three quarters of a wide page, centred, and the whole page when narrow.
    static func columnWidth(in page: CGFloat) -> CGFloat {
        page < Theme.scaled(900) ? page : (page * 0.75).rounded()
    }

    // MARK: - Timeline

    @ViewBuilder private func timeline(_ summary: TodaySummary, _ day: TodayTimeline, now: Date, namesProjects: Bool) -> some View {
        let groups = summary.focusGroups(limit: 10)
        if !day.earlier.isEmpty {
            heading("Earlier")
            ForEach(day.earlier) { event($0, now: now, highlighted: false) }
        }
        if hasCalendar { NowLine(now: now).padding(.vertical, 6).motion(value: day.earlier.count) }
        ForEach(day.current) { event($0, now: now, highlighted: true) }
        ForEach(groups, id: \.reason) { group in
            heading(group.reason.rawValue, count: group.tasks.count)
            ForEach(group.tasks) { task in
                row(task, namesProject: namesProjects, pressing: group.reason != .started).transition(.opacity)
            }
        }
        if summary.focus.count > 10 {
            Button("\(summary.focus.count - 10) more in Tasks") { state.taskProject = nil; state.section = .tasks }
                .buttonStyle(.flat).font(Theme.font(.label, .medium)).foregroundStyle(theme.accentDeep)
                .padding(.leading, TodayColumn.time + 20).padding(.vertical, 8)
        }
        if summary.focus.isEmpty && !store.tasks.isEmpty {
            Text("Nothing is due today or in progress.").font(Theme.font(.body)).foregroundStyle(theme.muted)
                .padding(.leading, TodayColumn.time + 20).padding(.vertical, 10)
        }
        if !day.later.isEmpty {
            heading("Later today")
            ForEach(day.later) { event($0, now: now, highlighted: false) }
        }
        if !summary.upcoming.isEmpty {
            heading("Coming up")
            ForEach(summary.upcoming, id: \.day) { group in
                ForEach(Array(group.tasks.enumerated()), id: \.element.id) { index, task in
                    row(task, namesProject: namesProjects, pressing: false, time: index == 0 ? dayLabel(group.day) : nil)
                }
            }
        }
    }

    private func event(_ event: DayEvent, now: Date, highlighted: Bool) -> some View {
        TimelineEventRow(event: event, mark: calendar.mark(for: event.calendar), now: now, highlighted: highlighted,
                         selected: selected?.id == event.id, actions: actions)
    }

    private func dayLabel(_ day: Date) -> String {
        Calendar.current.isDateInTomorrow(day) ? "Tmrw" : day.formatted(.dateTime.weekday(.abbreviated).day())
    }

    private func heading(_ text: String, count: Int = 0) -> some View {
        HStack(spacing: 6) {
            Text(text).font(Theme.font(.caption, .semibold)).foregroundStyle(theme.muted)
            if count > 0 { Text("\(count)").font(Theme.font(.caption)).monospacedDigit().foregroundStyle(theme.muted) }
        }
        .padding(.leading, TodayColumn.time + 20).padding(.top, 16).padding(.bottom, 4)
        .accessibilityAddTraits(.isHeader)
    }

    // MARK: - Recent notes

    @ViewBuilder private var recentNotes: some View {
        let notes = store.notes.sorted { $0.updatedAt > $1.updatedAt }.prefix(5)
        if !notes.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    Text("Recent notes").font(Theme.font(.label)).foregroundStyle(theme.muted).padding(.trailing, 4)
                    ForEach(Array(notes)) { note in
                        Button { state.openNote(note) } label: {
                            HStack(spacing: 6) {
                                GlyphIcon(.fileText, .small).foregroundStyle(theme.muted)
                                Text(note.displayTitle).font(Theme.font(.label, .medium)).foregroundStyle(theme.text).lineLimit(1)
                            }
                            .padding(.horizontal, 9).frame(height: Theme.scaled(26))
                            .background(theme.card, in: RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous))
                            .overlay { RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous).strokeBorder(theme.line) }
                            .hoverHighlight(theme, cornerRadius: Theme.Radius.small)
                        }.buttonStyle(.flat).help(origin(note)).accessibilityLabel("\(note.displayTitle), \(origin(note))")
                    }
                    Button("All notes") { state.section = .notes }.buttonStyle(.flat)
                        .font(Theme.font(.label, .medium)).foregroundStyle(theme.accentDeep).padding(.leading, 4)
                }.padding(.horizontal, Theme.Size.gutter).padding(.bottom, 12)
            }.scrollIndicators(.never)
        }
    }

    /// A task in the timeline. `time` fills the time column, as the day of the
    /// first task due on it.
    private func row(_ task: TaskItem, namesProject: Bool, pressing: Bool, time: String? = nil) -> some View {
        HStack(spacing: 10) {
            Text(time ?? "").font(Theme.font(.label)).monospacedDigit().foregroundStyle(theme.muted).lineLimit(1)
                .frame(width: TodayColumn.time, alignment: .leading)
            Button { Motion.perform { store.setDone(taskId: task.id, done: true) } } label: {
                StatusMark(status: store.status(for: task)).frame(width: Theme.IconSize.regular.points, height: Theme.Size.listRow)
                    .contentShape(Rectangle().inset(by: -6))
            }.buttonStyle(.flat).help("Mark as done").accessibilityLabel("Mark \(task.label) as done")
            Button { state.openTask(task) } label: {
                HStack(spacing: 10) {
                    Text(task.ticketID).font(Theme.code(.label)).foregroundStyle(theme.muted)
                        .frame(minWidth: Theme.scaled(48), alignment: .leading).fixedSize()
                    Text(task.label).font(Theme.font(.body, .medium)).foregroundStyle(theme.text).lineLimit(1).layoutPriority(1)
                    Spacer(minLength: 8)
                    // Fixed slots, so the same facts line up from row to row.
                    ZStack(alignment: .leading) {
                        if let project = task.project, !project.isEmpty { ProjectLabel(name: project, store: store, showsName: namesProject) }
                    }.frame(width: Theme.scaled(namesProject ? 140 : 18), alignment: .leading)
                    ZStack { if let name = task.assignee, !name.isEmpty { AssigneeMark(name: name) } }.frame(width: Theme.scaled(22))
                    ZStack { if task.taskPriority != .none { PriorityMark(priority: task.taskPriority) } }.frame(width: Theme.IconSize.regular.points)
                    DueLabel(task: task).padding(.horizontal, 7).frame(height: Theme.scaled(22))
                        .background(pressing ? theme.attention.opacity(0.11) : .clear, in: RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous))
                        .frame(minWidth: Theme.scaled(56), alignment: .trailing)
                }.frame(height: Theme.Size.listRow).contentShape(Rectangle())
            }.buttonStyle(.flat).help("Open \(task.ticketID)")
        }
        .padding(.horizontal, 10).hoverHighlight(theme, cornerRadius: Theme.Radius.control)
    }

    private var calendarPrompt: some View {
        HStack(spacing: 12) {
            GlyphIcon(.calendar).foregroundStyle(theme.muted)
            Text("Connect a calendar to see today’s meetings here.").font(Theme.font(.body)).foregroundStyle(theme.muted)
            Spacer(minLength: 8)
            Button("Set up calendar") { state.section = .calendar }.buttonStyle(.secondaryAction)
        }
        .padding(.leading, TodayColumn.time + 20).padding(.trailing, 10).padding(.top, 24)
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
        }.padding(.vertical, 56).frame(maxWidth: .infinity)
    }
}
