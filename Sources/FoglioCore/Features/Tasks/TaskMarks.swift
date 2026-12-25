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
        }
    }
}

extension TaskBoardStatus {
    /// Extra steps such as "In review" get their own color, which stays the
    /// same when the status is renamed or moved.
    private var extraMark: Mark? {
        category == .inProgress && id != "in_progress" ? Mark.named(id, among: [.pink, .violet, .teal]) : nil
    }
    /// Readable as text.
    func color(_ theme: Theme) -> Color { extraMark?.color(theme) ?? category.color(theme) }
    /// For icons and washes.
    func vivid(_ theme: Theme) -> Color {
        if let extraMark { return extraMark.vivid(theme) }
        return switch category {
        case .backlog: theme.muted
        case .todo: Mark.blue.vivid(theme)
        case .inProgress: theme.ownProgress ?? Mark.amber.vivid(theme)
        case .done: theme.ownDone ?? Mark.green.vivid(theme)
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
        case .high: Mark.amber.color(theme)
        case .normal: Mark.blue.color(theme)
        case .low, .none: theme.muted
        }
    }
    @MainActor func image(_ theme: Theme) -> NSImage { (self == .none ? Glyph.minus : .flag).image(tint: color(theme)) }
}

/// A priority flag, for rows with little room.
struct PriorityMark: View {
    let priority: TaskPriority
    @Environment(\.theme) private var theme
    var body: some View {
        Group { if priority == .none { Color.clear } else { GlyphIcon(.flag).foregroundStyle(priority.color(theme)) } }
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
        TaskChip(text: priority.label, symbol: .flag, color: priority.color(theme))
            .accessibilityElement(children: .ignore).accessibilityLabel("\(priority.label) priority")
    }
}

struct DueLabel: View {
    let task: TaskItem
    /// With a clock and a background, for cards.
    var chip = false
    @Environment(\.theme) private var theme
    var body: some View {
        if let date = task.dueDate {
            let today = Calendar.current.startOfDay(for: Clock.now())
            let day = Calendar.current.startOfDay(for: date)
            let pressing = !task.done && day <= today
            let text = day == today ? "Today" : date.formatted(.dateTime.day().month(.abbreviated))
            Group {
                if chip { TaskChip(text: text, symbol: .clock, color: pressing ? theme.attention : nil) } else {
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

/// How many sub-items are done, as a count above one segment for each.
struct SubItemProgress: View {
    let done: Int
    let total: Int
    @Environment(\.theme) private var theme
    var body: some View {
        VStack(spacing: 7) {
            HStack(spacing: 6) {
                GlyphIcon(.listChecks, .small)
                Text("Sub-items")
                Spacer(minLength: 0)
                Text("\(done)/\(total)").monospacedDigit()
            }.font(Theme.font(.label)).foregroundStyle(theme.muted)
            // Segments become too thin to count, so a long list is one bar.
            HStack(spacing: 3) {
                if total <= 10 {
                    ForEach(0..<total, id: \.self) { Capsule().fill($0 < done ? fill : theme.selected) }
                } else {
                    Capsule().fill(theme.selected).overlay {
                        GeometryReader { Capsule().fill(fill).frame(width: $0.size.width * CGFloat(done) / CGFloat(total)) }
                    }
                }
            }.frame(height: 4)
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("\(done) of \(total) sub-items done")
    }
    private var fill: Color { theme.ownDone ?? Mark.green.vivid(theme) }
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
        let ink = Mark.named(name).color(theme)
        Text(name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased())
            .font(Theme.font(.micro, .semibold)).foregroundStyle(ink)
            .frame(width: size, height: size).background(ink.opacity(0.16), in: Circle())
            .help(name).accessibilityElement(children: .ignore).accessibilityLabel("Assigned to \(name)")
    }
}

/// The parent of a sub-item, by its key and title.
struct ParentLabel: View {
    let parent: TaskItem
    @Environment(\.theme) private var theme
    var body: some View {
        HStack(spacing: 5) {
            Image(nsImage: parent.kind.image).resizable().frame(width: Theme.scaled(13), height: Theme.scaled(13))
            Text(parent.ticketID).font(Theme.font(.caption, .medium)).monospacedDigit().foregroundStyle(theme.text)
            Text(parent.label).font(Theme.font(.caption)).foregroundStyle(theme.muted)
        }.lineLimit(1).help("Part of \(parent.ticketID) · \(parent.label)")
            .accessibilityElement(children: .ignore).accessibilityLabel("Part of \(parent.ticketID), \(parent.label)")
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
    /// Strong enough for white letters, and for both light and dark pages.
    private var fill: NSColor {
        switch type {
        case .story: NSColor(Color(hex: 0x2B8A57))
        case .task: NSColor(Color(hex: 0x2F7CD3))
        case .bug: NSColor(Color(hex: 0xD6452A))
        }
    }
    /// One image for rows, cards and native menus.
    @MainActor var image: NSImage {
        if let image = Self.images[self] { return image }
        let glyph: Glyph? = switch type { case .story: .bookmark; case .task: .check; case .bug: nil }
        let mark = glyph?.image(.small), fill = fill, outlined = isSubItem, ink = outlined ? fill : .white
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            let square = NSBezierPath(roundedRect: outlined ? rect.insetBy(dx: 0.75, dy: 0.75) : rect, xRadius: 3.5, yRadius: 3.5)
            fill.withAlphaComponent(outlined ? 0.14 : 1).setFill(); square.fill()
            if outlined { fill.setStroke(); square.lineWidth = 1.5; square.stroke() }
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
