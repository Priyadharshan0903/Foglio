import SwiftUI

/// Status, priority, due date and assignee, drawn the same way on every page.
struct StatusMark: View {
    let status: TaskBoardStatus
    @Environment(\.theme) private var theme
    var body: some View {
        LucideIcon(status.symbol)
            .contentTransition(.opacity).motion(value: status.id)
            .foregroundStyle(color).frame(width: 16, height: 16)
            .accessibilityElement(children: .ignore).accessibilityLabel(status.label)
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
                LucideIcon(.squareAlert)
                    .foregroundStyle(Mark.coral.color(theme))
            case .none:
                Color.clear
            default:
                // The faint bars show how far below the top level it is.
                ZStack {
                    LucideIcon(.signalHigh).opacity(0.22)
                    LucideIcon(priority.symbol)
                }.foregroundStyle(theme.text.opacity(0.8))
            }
        }
        .frame(width: 16, height: 16).help(priority.label)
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
                .font(Theme.font(.label, pressing ? .medium : .regular)).monospacedDigit().lineLimit(1)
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
            .font(Theme.font(.micro, .semibold)).foregroundStyle(theme.text)
            .frame(width: 20, height: 20).background(theme.selected, in: Circle())
            .help(name).accessibilityLabel("Assigned to \(name)")
    }
}
