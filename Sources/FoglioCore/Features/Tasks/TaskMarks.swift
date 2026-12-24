import SwiftUI

/// Status, priority, due date and assignee, drawn the same way on every page.
struct StatusMark: View {
    let status: TaskBoardStatus
    var size: CGFloat = 13
    @Environment(\.theme) private var theme
    var body: some View {
        Image(systemName: status.symbol).font(.system(size: size))
            .contentTransition(.symbolEffect(.replace)).motion(value: status.id)
            .foregroundStyle(color).frame(width: size + 3, height: size + 3)
            .accessibilityLabel(status.label)
    }
    private var color: Color {
        switch status.category {
        case .backlog, .todo: theme.muted
        case .inProgress: Mark.amber.color(theme)
        case .done: Mark.green.color(theme)
        }
    }
}

struct PriorityMark: View {
    let priority: TaskPriority
    @Environment(\.theme) private var theme
    var body: some View {
        Group {
            switch priority {
            case .urgent:
                Image(systemName: "exclamationmark.square.fill").font(.system(size: 12))
                    .foregroundStyle(Mark.coral.color(theme))
            case .none:
                Color.clear
            default:
                let filled = [TaskPriority.high: 3, .normal: 2, .low: 1][priority] ?? 0
                HStack(alignment: .bottom, spacing: 1.5) {
                    ForEach(1...3, id: \.self) { bar in
                        RoundedRectangle(cornerRadius: 1).fill(theme.text.opacity(bar <= filled ? 0.75 : 0.2))
                            .frame(width: 2.5, height: CGFloat(2 + bar * 3))
                    }
                }
            }
        }
        .frame(width: 14, height: 14).help(priority.label)
        .accessibilityElement(children: .ignore).accessibilityLabel(priority.label)
    }
}

struct DueLabel: View {
    let task: TaskItem
    @Environment(\.theme) private var theme
    var body: some View {
        if let date = task.dueDate {
            let today = Calendar.current.startOfDay(for: Clock.now())
            let day = Calendar.current.startOfDay(for: date)
            let pressing = !task.done && day <= today
            Text(day == today ? "Today" : date.formatted(.dateTime.day().month(.abbreviated)))
                .font(Typo.sans(11.5, pressing ? .medium : .regular)).monospacedDigit().lineLimit(1)
                .foregroundStyle(pressing ? Mark.coral.color(theme) : theme.muted)
                .help(!task.done && day < today ? "Overdue" : "Due date")
                .accessibilityLabel(!task.done && day < today ? "Overdue, \(date.formatted(date: .long, time: .omitted))"
                                    : "Due \(date.formatted(date: .long, time: .omitted))")
        }
    }
}

struct AssigneeMark: View {
    let name: String
    @Environment(\.theme) private var theme
    var body: some View {
        Text(name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased())
            .font(Typo.sans(9, .semibold)).foregroundStyle(theme.text)
            .frame(width: 20, height: 20).background(theme.selected, in: Circle())
            .help(name).accessibilityLabel("Assigned to \(name)")
    }
}
