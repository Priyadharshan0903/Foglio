import SwiftUI

/// Status, priority, due date and assignee, drawn the same way on every page.
struct StatusMark: View {
    let status: TaskBoardStatus
    @Environment(\.theme) private var theme
    var body: some View {
        LucideIcon(status.symbol)
            .contentTransition(.opacity).motion(value: status.id)
            .foregroundStyle(status.category.color(theme)).frame(width: Theme.scaled(16), height: Theme.scaled(16))
            .accessibilityElement(children: .ignore).accessibilityLabel(status.label)
    }
}

extension TaskWorkflow {
    func color(_ theme: Theme) -> Color {
        switch self {
        case .backlog, .todo: theme.muted
        case .inProgress: Mark.blue.color(theme)
        case .done: Mark.green.color(theme)
        }
    }
}

/// A status name in the colour of its category, for column headings.
struct StatusPill: View {
    let status: TaskBoardStatus
    @Environment(\.theme) private var theme
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.small), color = status.category.color(theme)
        Text(status.label).font(Theme.font(.label, .medium)).lineLimit(1)
            .foregroundStyle([.backlog, .todo].contains(status.category) ? theme.text : color)
            .padding(.horizontal, 7).frame(height: Theme.scaled(22))
            .background(color.opacity(0.13), in: shape).overlay { shape.strokeBorder(color.opacity(0.4)) }
            .help(status.name)
    }
}

struct PriorityMark: View {
    let priority: TaskPriority
    @Environment(\.theme) private var theme
    var body: some View {
        Group { if priority == .none { Color.clear } else { LucideIcon(priority.symbol).foregroundStyle(color) } }
        .frame(width: Theme.scaled(16), height: Theme.scaled(16)).help(priority.label)
        .accessibilityElement(children: .ignore).accessibilityLabel(priority.label)
    }
    private var color: Color {
        switch priority {
        case .urgent, .high: Mark.coral.color(theme)
        case .normal: Mark.amber.color(theme)
        case .low: Mark.blue.color(theme)
        case .none: theme.muted
        }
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
    var size: CGFloat = 20
    @Environment(\.theme) private var theme
    var body: some View {
        Text(name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased())
            .font(Theme.font(.micro, .semibold)).foregroundStyle(theme.text)
            .frame(width: size, height: size).background(theme.selected, in: Circle())
            .help(name).accessibilityLabel("Assigned to \(name)")
    }
}

/// The colored square for a story, task or bug.
struct TypeMark: View {
    let type: TaskType
    var body: some View {
        Image(nsImage: type.image).help(type.label)
            .accessibilityElement(children: .ignore).accessibilityLabel(type.label)
    }
}

extension TaskType {
    /// White on a color that is strong enough for both light and dark pages.
    private var fill: NSColor {
        switch self {
        case .story: NSColor(Color(hex: 0x2B8A57))
        case .task: NSColor(Color(hex: 0x2F7CD3))
        case .bug: NSColor(Color(hex: 0xD6452A))
        }
    }
    /// One image for rows, cards and native menus.
    @MainActor var image: NSImage {
        if let image = Self.images[self] { return image }
        let glyph: Lucide? = switch self { case .story: .bookmark; case .task: .check; case .bug: nil }
        let mark = glyph?.image(.small), fill = fill
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            fill.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 3.5, yRadius: 3.5).fill()
            guard let mark else {
                NSColor.white.setFill()
                NSBezierPath(ovalIn: rect.insetBy(dx: 4.5, dy: 4.5)).fill()
                return true
            }
            let tinted = NSImage(size: mark.size, flipped: false) { bounds in
                mark.draw(in: bounds)
                NSColor.white.setFill(); bounds.fill(using: .sourceAtop)
                return true
            }
            // Drawn twice, because the thin outline fades at this size.
            for _ in 0..<2 { tinted.draw(in: rect.insetBy(dx: 2.5, dy: 2.5)) }
            return true
        }
        Self.images[self] = image
        return image
    }
    @MainActor private static var images: [TaskType: NSImage] = [:]
}
