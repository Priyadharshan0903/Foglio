import SwiftUI

/// Status, priority, due date and assignee, drawn the same way on every page.
struct StatusMark: View {
    let status: TaskBoardStatus
    @Environment(\.theme) private var theme
    var body: some View {
        GlyphIcon(status.symbol)
            .contentTransition(.opacity).motion(value: status.id)
            .foregroundStyle(status.vivid(theme)).frame(width: Theme.scaled(16), height: Theme.scaled(16))
            .help(status.label)
            .accessibilityElement(children: .ignore).accessibilityLabel(status.label)
    }
}

extension TaskWorkflow {
    func color(_ theme: Theme) -> Color {
        switch self {
        case .backlog: theme.muted
        case .todo: Mark.blue.color(theme)
        case .inProgress: theme.progress
        case .done: theme.done
        case .canceled: theme.muted
        }
    }
}

extension TaskBoardStatus {
    /// Extra steps such as "In review" get their own color, which stays the
    /// same when the status is renamed or moved.
    private var extraMark: Mark? {
        category == .inProgress && id != "in_progress" ? Mark.named(id, among: [.pink, .violet, .teal]) : nil
    }
    private var chosen: UInt32? {
        guard let color, color.count == 7, color.hasPrefix("#") else { return nil }
        return UInt32(color.dropFirst(), radix: 16)
    }
    /// Readable as text.
    func color(_ theme: Theme) -> Color {
        if let chosen { return Color(hex: Shade.readable(chosen, on: Shade.hex(theme.page))) }
        return extraMark?.color(theme) ?? category.color(theme)
    }
    /// For icons and washes.
    func vivid(_ theme: Theme) -> Color {
        if let chosen { return Color(hex: chosen) }
        if let extraMark { return extraMark.vivid(theme) }
        return switch category {
        case .backlog: theme.muted
        case .todo: Mark.blue.vivid(theme)
        case .inProgress: theme.ownProgress ?? Mark.amber.vivid(theme)
        case .done: theme.ownDone ?? Mark.green.vivid(theme)
        case .canceled: theme.muted
        }
    }
    @MainActor func image(_ theme: Theme) -> NSImage { symbol.image(tint: vivid(theme)) }
}

/// The heading of a board column or list group, washed in its status color.
struct StatusHeading<Leading: View, Actions: View>: View {
    let status: TaskBoardStatus
    let count: Int
    let tint: Double
    @ViewBuilder var leading: Leading
    @ViewBuilder var actions: Actions
    @Environment(\.theme) private var theme
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.control), wash = status.vivid(theme)
        HStack(spacing: 6) {
            leading
            StatusMark(status: status)
            Text(status.label).font(Theme.font(.document, .medium)).foregroundStyle(theme.text).lineLimit(1).help(status.name)
            Text("\(count)").font(Theme.font(.label, .medium)).monospacedDigit().foregroundStyle(status.color(theme))
                .padding(.horizontal, 6).frame(minWidth: Theme.scaled(20)).frame(height: Theme.scaled(20))
                .background(wash.opacity(tint), in: RoundedRectangle(cornerRadius: Theme.Radius.small)).fixedSize()
                .accessibilityLabel(count == 1 ? "1 task" : "\(count) tasks")
            Spacer(minLength: 0)
            actions
        }
        .padding(.leading, 10).padding(.trailing, 3).frame(height: Theme.Size.listRow)
        // Opaque beneath the wash, because rows scroll under a pinned heading.
        .background(wash.opacity(tint), in: shape).background(theme.page, in: shape)
        .accessibilityElement(children: .contain)
    }
}

extension StatusHeading where Leading == EmptyView {
    init(status: TaskBoardStatus, count: Int, tint: Double, @ViewBuilder actions: () -> Actions) {
        self.init(status: status, count: count, tint: tint, leading: { EmptyView() }, actions: actions)
    }
}

extension TaskPriority {
    func color(_ theme: Theme) -> Color {
        switch self {
        case .urgent: theme.attention
        case .high: Mark.coral.color(theme)
        case .normal: Mark.amber.color(theme)
        case .low: Mark.blue.color(theme)
        case .none: theme.muted
        }
    }
    /// Points up for more pressing work, so it does not depend on color.
    var symbol: Glyph {
        switch self {
        case .urgent: .chevronsUp
        case .high: .chevronUp
        case .normal: .equal
        case .low: .chevronDown
        case .none: .minus
        }
    }
    @MainActor func image(_ theme: Theme) -> NSImage { symbol.image(tint: color(theme)) }
}

/// A priority arrow, for rows with little room.
struct PriorityMark: View {
    let priority: TaskPriority
    /// Keeps color for high and urgent work, where many are shown together.
    var quiet = false
    @Environment(\.theme) private var theme
    var body: some View {
        let color = quiet && priority != .high && priority != .urgent ? theme.muted : priority.color(theme)
        Group { if priority == .none { Color.clear } else { GlyphIcon(priority.symbol).foregroundStyle(color) } }
        .frame(width: Theme.scaled(16), height: Theme.scaled(16)).help(priority.label)
        .accessibilityElement(children: .ignore).accessibilityLabel(priority.label)
    }
}

/// A short fact on a wash of its own color, such as "High" or "Blocked".
struct TaskChip: View {
    let text: String
    var symbol: Glyph?
    var color: Color?
    @Environment(\.theme) private var theme
    var body: some View {
        HStack(spacing: 5) {
            if let symbol { GlyphIcon(symbol, .small) }
            Text(text).font(Theme.font(.label, color == nil ? .regular : .medium)).monospacedDigit().lineLimit(1)
        }
        .foregroundStyle(color ?? theme.muted).padding(.horizontal, 7).frame(height: Theme.scaled(22))
        .background((color ?? theme.text).opacity(color == nil ? 0.05 : 0.11), in: RoundedRectangle(cornerRadius: Theme.Radius.small))
    }
}

struct PriorityChip: View {
    let priority: TaskPriority
    @Environment(\.theme) private var theme
    var body: some View {
        TaskChip(text: priority.label, symbol: priority.symbol, color: priority.color(theme))
            .accessibilityElement(children: .ignore).accessibilityLabel("\(priority.label) priority")
    }
}

struct DueLabel: View {
    let task: TaskItem
    /// With a clock, in the shell of a card's other tags.
    var chip = false
    @Environment(\.theme) private var theme
    var body: some View {
        if let date = task.dueDate {
            let today = Calendar.current.startOfDay(for: Clock.now())
            let day = Calendar.current.startOfDay(for: date)
            let pressing = !task.done && day <= today
            let text = day == today ? "Today" : date.formatted(.dateTime.day().month(.abbreviated))
            Group {
                if chip {
                    HStack(spacing: 4) { GlyphIcon(.clock, .small); Text(text).monospacedDigit() }
                        .foregroundStyle(pressing ? theme.attention : theme.muted).modifier(CardPill())
                } else {
                    Text(text).font(Theme.font(.label, pressing ? .medium : .regular)).monospacedDigit().lineLimit(1)
                        .foregroundStyle(pressing ? theme.attention : theme.muted)
                }
            }
            .help(!task.done && day < today ? "Overdue" : "Due date")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(!task.done && day < today ? "Overdue, \(date.formatted(date: .long, time: .omitted))"
                                : "Due \(date.formatted(date: .long, time: .omitted))")
        }
    }
}

/// A small circle that fills as work is finished.
struct ProgressRing: View {
    let value: Double
    @Environment(\.theme) private var theme
    var body: some View {
        Circle().stroke(theme.selected, lineWidth: 2.5)
            .overlay {
                Circle().trim(from: 0, to: value).stroke(theme.ownDone ?? Mark.green.vivid(theme), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: Theme.scaled(14), height: Theme.scaled(14)).motion(value: value).accessibilityHidden(true)
    }
}

struct AssigneeMark: View {
    let name: String
    var size: CGFloat = 20
    @Environment(\.theme) private var theme
    var body: some View {
        let mark = Mark.named(name)
        Text(name.split(separator: " ").filter { $0.first != "(" }.prefix(2).compactMap(\.first).map(String.init).joined().uppercased())
            .font(Theme.font(.micro, .semibold)).foregroundStyle(mark.color(theme))
            .frame(width: size, height: size).background(mark.soft(theme), in: Circle())
            .help(name).accessibilityElement(children: .ignore).accessibilityLabel("Assigned to \(name)")
    }
}

/// The colored square for a story, task or bug. Sub-items have an outlined one.
struct TypeMark: View {
    let kind: TaskKind
    var body: some View {
        Image(nsImage: kind.image).help(kind.label)
            .accessibilityElement(children: .ignore).accessibilityLabel(kind.label)
    }
}

extension TaskKind {
    private var mark: Mark { switch type { case .story: .green; case .task: .blue; case .bug: .coral } }
    /// One image for rows, cards and native menus.
    @MainActor var image: NSImage {
        if let image = Self.images[self] { return image }
        let glyph: Glyph? = switch type { case .story: .bookmark; case .task: .check; case .bug: nil }
        let mark = glyph?.image(.small), tile = self.mark.tile, outlined = isSubItem, ink = outlined ? tile.line : tile.ink
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            let square = NSBezierPath(roundedRect: outlined ? rect.insetBy(dx: 0.75, dy: 0.75) : rect, xRadius: 3.5, yRadius: 3.5)
            tile.fill.withAlphaComponent(outlined ? 0.14 : 1).setFill(); square.fill()
            if outlined { tile.line.setStroke(); square.lineWidth = 1.5; square.stroke() }
            guard let mark else {
                ink.setFill()
                NSBezierPath(ovalIn: rect.insetBy(dx: 4.5, dy: 4.5)).fill()
                return true
            }
            let tinted = NSImage(size: mark.size, flipped: false) { bounds in
                mark.draw(in: bounds)
                ink.setFill(); bounds.fill(using: .sourceAtop)
                return true
            }
            // Drawn twice, because the thin outline fades at this size.
            for _ in 0..<2 { tinted.draw(in: rect.insetBy(dx: 2.5, dy: 2.5)) }
            return true
        }
        Self.images[self] = image
        return image
    }
    @MainActor private static var images: [TaskKind: NSImage] = [:]
}
