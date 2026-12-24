import SwiftUI

/// Where each dated task sits in time: from the day it was created to its due date.
struct TimelineModel {
    struct Row: Identifiable {
        let task: TaskItem
        let due: Date
        let start: Int
        let days: Int
        var id: UUID { task.id }
    }
    struct Group: Identifiable {
        let project: String
        let rows: [Row]
        var id: String { project }
    }

    let first: Date
    let days: Int
    let today: Int
    let groups: [Group]
    /// Tasks left out because they have no due date.
    let undated: Int

    init(tasks: [TaskItem], now: Date = Clock.now(), calendar: Calendar = .current) {
        let today = calendar.startOfDay(for: now)
        func offset(_ date: Date, from first: Date) -> Int { calendar.dateComponents([.day], from: first, to: calendar.startOfDay(for: date)).day ?? 0 }
        let dated = tasks.compactMap { task in task.dueDate.map { (task: task, due: $0) } }
        undated = tasks.count - dated.count
        // Old tasks would stretch the chart for months, so their bars start at the
        // edge. Overdue work stays there however old it is; old finished work does not.
        let earliest = dated.map { min($0.task.createdAt, $0.due) }.min() ?? today
        let floor = calendar.date(byAdding: .day, value: -56, to: today)!
        let padded = calendar.date(byAdding: .day, value: -3, to: max(min(earliest, today), floor))!
        var weeks = calendar; weeks.firstWeekday = 2
        let first = weeks.dateInterval(of: .weekOfYear, for: padded)?.start ?? padded
        self.first = first
        self.today = offset(today, from: first)
        let last = dated.map { offset($0.due, from: first) }.max() ?? 0
        days = min(max(last, self.today) + 15, 400)
        let limit = days
        groups = Dictionary(grouping: dated) { $0.task.project ?? "" }.map { project, tasks in
            Group(project: project, rows: tasks.compactMap { task, due in
                let dueDay = offset(due, from: first), end = max(0, dueDay)
                guard dueDay >= 0 || !task.done else { return nil }
                let start = min(max(0, offset(task.createdAt, from: first)), end, limit - 1)
                return Row(task: task, due: due, start: start, days: max(1, min(end, limit - 1) - start + 1))
            }.sorted { ($0.start + $0.days, $0.task.label) < ($1.start + $1.days, $1.task.label) })
        }.filter { !$0.rows.isEmpty }.sorted { a, b in
            // Work without a project goes last.
            if a.project.isEmpty != b.project.isEmpty { return b.project.isEmpty }
            return a.project.localizedStandardCompare(b.project) == .orderedAscending
        }
    }
}

struct TaskTimeline: View {
    let tasks: [TaskItem]
    let state: AppState
    let store: Store
    let onOpen: (TaskItem) -> Void
    @Environment(\.theme) private var theme
    private let day: CGFloat = 24, row = Theme.Size.listRow, header = Theme.Size.row, names = Theme.scaled(230)

    var body: some View {
        let model = TimelineModel(tasks: tasks)
        VStack(spacing: 0) {
            if model.groups.isEmpty {
                VStack(spacing: 6) {
                    Text("Nothing to place on the timeline").font(Theme.font(.heading, .semibold)).foregroundStyle(theme.text)
                    Text("Open and recently finished tasks appear here once they have a due date.").font(Theme.font(.body)).foregroundStyle(theme.muted)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                GeometryReader { geometry in
                    ScrollView(.vertical) {
                        HStack(alignment: .top, spacing: 0) {
                            nameColumn(model).frame(width: names)
                            ScrollViewReader { proxy in
                                ScrollView(.horizontal) { chart(model, minHeight: geometry.size.height) }
                                    .onAppear { proxy.scrollTo("today", anchor: UnitPoint(x: 0.4, y: 0)) }
                                    .overlay(alignment: .leading) { Rectangle().fill(theme.line).frame(width: 1) }
                            }
                        }
                    }
                }
                if model.undated > 0 {
                    Text("\(model.undated) \(model.undated == 1 ? "task has" : "tasks have") no due date and \(model.undated == 1 ? "is" : "are") not shown.")
                        .font(Theme.font(.label)).foregroundStyle(theme.muted).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 20).frame(height: Theme.Size.listRow)
                        .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
                }
            }
        }
        .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
    }

    private func nameColumn(_ model: TimelineModel) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            theme.page.frame(height: header).overlay(alignment: .bottom) { Rectangle().fill(theme.line).frame(height: 1) }
                .modifier(StaysAtTop())
            ForEach(model.groups) { group in
                HStack(spacing: 8) {
                    if !group.project.isEmpty { ProjectMark(name: group.project, store: store) }
                    Text(group.project.isEmpty ? "No project" : group.project).font(Theme.font(.body, .semibold)).foregroundStyle(theme.text).lineLimit(1)
                    Text("\(group.rows.count)").font(Theme.font(.label)).monospacedDigit().foregroundStyle(theme.muted)
                }.padding(.horizontal, 20).frame(height: row).accessibilityAddTraits(.isHeader)
                ForEach(group.rows) { item in
                    Button { onOpen(item.task) } label: {
                        HStack(spacing: 8) {
                            StatusMark(status: store.status(for: item.task))
                            Text(item.task.label).font(Theme.font(.body)).foregroundStyle(item.task.done ? theme.muted : theme.text).lineLimit(1)
                            Spacer(minLength: 0)
                        }.padding(.leading, 20).padding(.trailing, 10).frame(height: row).hoverHighlight(theme, cornerRadius: 0)
                    }.buttonStyle(.flat).help("Open \(item.task.ticketID)")
                }
            }
        }
    }

    private func chart(_ model: TimelineModel, minHeight: CGFloat) -> some View {
        let width = CGFloat(model.days) * day
        let today = (CGFloat(model.today) + 0.5) * day
        return VStack(alignment: .leading, spacing: 0) {
            dates(model).frame(width: width, height: header)
                .overlay(alignment: .leading) {
                    Text("Today").font(Theme.font(.micro, .semibold)).foregroundStyle(theme.isDark ? theme.bg : .white)
                        .padding(.horizontal, 6).frame(height: Theme.scaled(18)).background(Mark.coral.color(theme), in: RoundedRectangle(cornerRadius: Theme.Radius.small))
                        .fixedSize().frame(width: 1).id("today").padding(.leading, today)
                }
                .accessibilityHidden(true).modifier(StaysAtTop())
            ForEach(model.groups) { group in
                Color.clear.frame(width: width, height: row)
                ForEach(group.rows) { item in bar(item).frame(width: width, height: row, alignment: .leading) }
            }
            Color.clear.frame(height: 16)
        }
        .frame(minHeight: minHeight, alignment: .top)
        .background(alignment: .topLeading) { grid(model).accessibilityHidden(true) }
        .overlay(alignment: .topLeading) {
            Rectangle().fill(Mark.coral.color(theme)).frame(width: 1.5).padding(.leading, today - 0.25).padding(.top, header)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    private func dates(_ model: TimelineModel) -> some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(theme.page))
            for index in stride(from: 0, to: model.days, by: 7) {
                let date = Calendar.current.date(byAdding: .day, value: index, to: model.first)!
                let x = CGFloat(index) * day
                context.fill(Path(CGRect(x: x, y: 0, width: 1, height: size.height)), with: .color(theme.line))
                // The Today label would cover a date this close to it.
                if abs(CGFloat(model.today - index) - 1) < 2 { continue }
                context.draw(Text(date, format: .dateTime.day().month(.abbreviated)).font(Theme.font(.label)).foregroundStyle(theme.muted),
                             at: CGPoint(x: x + 8, y: size.height / 2), anchor: .leading)
            }
            context.fill(Path(CGRect(x: 0, y: size.height - 1, width: size.width, height: 1)), with: .color(theme.line))
        }
    }

    /// Weekend shading and week lines.
    private func grid(_ model: TimelineModel) -> some View {
        Canvas { context, size in
            for index in 0..<model.days {
                let x = CGFloat(index) * day
                if Calendar.current.isDateInWeekend(Calendar.current.date(byAdding: .day, value: index, to: model.first)!) {
                    context.fill(Path(CGRect(x: x, y: 0, width: day, height: size.height)), with: .color(theme.track))
                }
                if index % 7 == 0 { context.fill(Path(CGRect(x: x, y: 0, width: 1, height: size.height)), with: .color(theme.line)) }
            }
        }
    }

    private func bar(_ item: TimelineModel.Row) -> some View {
        let color = item.task.project.map { $0.isEmpty ? theme.muted : Mark.named($0).color(theme) } ?? theme.muted
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.small)
        return Button { onOpen(item.task) } label: {
            shape.fill(color.opacity(item.task.done ? 0.10 : 0.26))
                .overlay { shape.strokeBorder(color.opacity(item.task.done ? 0.25 : 0.55)) }
                .frame(width: CGFloat(item.days) * day - 4, height: Theme.scaled(20))
        }
        .buttonStyle(.flat).tracksTaskFrame(item.id, in: state).padding(.leading, CGFloat(item.start) * day + 2)
        .help("\(item.task.label)\nDue \(item.due.formatted(date: .long, time: .omitted))")
        .accessibilityLabel("\(item.task.label), due \(item.due.formatted(date: .long, time: .omitted))")
        .motion(value: item.start).motion(value: item.days)
    }
}

/// Keeps the dates in view while the tasks scroll beneath them.
private struct StaysAtTop: ViewModifier {
    func body(content: Content) -> some View {
        content.visualEffect { content, proxy in
            content.offset(y: max(0, -proxy.frame(in: .scrollView(axis: .vertical)).minY))
        }.zIndex(1)
    }
}
