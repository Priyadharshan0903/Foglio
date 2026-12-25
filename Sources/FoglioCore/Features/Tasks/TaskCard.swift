import SwiftUI

/// A task on the board: its key and what needs notice, then its title, the
/// story it belongs to, and its details beside whoever does it.
struct TaskCard: View {
    let task: TaskItem
    let store: Store
    /// Inside a project, its name is already in the page title.
    let showsProject: Bool
    let shadows: Bool
    let animateCompletion: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        let blocked = store.tasks.contains { (task.blockedBy ?? []).contains($0.id) && !$0.done }
        VStack(alignment: .leading, spacing: Theme.spaced(8)) {
            // Drops the least important facts first when a lane is narrow.
            ViewThatFits(in: .horizontal) {
                facts(blocked: blocked, blockedName: true, estimate: true)
                facts(blocked: blocked, blockedName: false, estimate: true)
                facts(blocked: blocked, blockedName: false, estimate: false)
            }.frame(height: CardPill.height)
            VStack(alignment: .leading, spacing: Theme.spaced(5)) {
                TaskTitle(task: task, theme: theme, font: Theme.font(.document, .medium), lineLimit: 3, animateCompletion: animateCompletion)
                if task.kind.isSubItem, let parent = store.parent(of: task) { ParentTag(parent: parent) }
            }
            PullRequestLine(pullRequests: store.pullRequests[task.id] ?? [])
            details
        }
        .padding(Theme.spaced(12)).frame(maxWidth: .infinity, alignment: .leading)
        .hoverHighlight(theme, cornerRadius: Theme.Radius.control)
        .modifier(CardSurface(stripe: blocked ? Mark.amber.vivid(theme) : nil, shadows: shadows))
    }

    private func facts(blocked: Bool, blockedName: Bool, estimate showsEstimate: Bool) -> some View {
        HStack(spacing: 7) {
            TypeMark(kind: task.kind)
            Text(task.ticketID).font(Theme.code(.caption)).strikethrough(task.done).foregroundStyle(theme.muted).fixedSize()
            Spacer(minLength: 0)
            if blocked { BlockedMark(showsName: blockedName) }
            if showsEstimate, let points = task.estimate {
                Text("\(points)").font(Theme.font(.caption, .medium)).monospacedDigit().foregroundStyle(theme.muted)
                    .padding(.horizontal, 5).frame(minWidth: CardPill.height).frame(height: CardPill.height)
                    .background(theme.hover, in: RoundedRectangle(cornerRadius: Theme.Radius.small)).fixedSize()
                    .help(points == 1 ? "1 point" : "\(points) points")
                    .accessibilityElement(children: .ignore).accessibilityLabel(points == 1 ? "1 point" : "\(points) points")
            }
            if task.taskPriority != .none { PriorityMark(priority: task.taskPriority, quiet: true) }
        }
    }

    @ViewBuilder private var details: some View {
        let project = showsProject ? task.project ?? "" : "", labels = task.labels ?? [], assignee = task.assignee ?? ""
        let children = store.tasks.filter { $0.parentID == task.id }, files = task.attachments?.count ?? 0
        let tagged = !project.isEmpty || !labels.isEmpty || task.dueDate != nil || !children.isEmpty || files > 0
        if tagged || !assignee.isEmpty {
            HStack(alignment: .bottom, spacing: 8) {
                FlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(labels, id: \.self) { ColorTag(text: $0, name: $0) }
                    DueLabel(task: task, chip: true)
                    if !children.isEmpty { progress(of: children) }
                    if files > 0 { attachments(files) }
                    if !project.isEmpty {
                        WidthLimit(CardPill.widest) { ProjectLabel(name: project, store: store).font(Theme.font(.caption)) }.frame(height: CardPill.height)
                    }
                }
                Spacer(minLength: 0)
                if !assignee.isEmpty { AssigneeMark(name: assignee, size: CardPill.height) }
            }
        }
    }

    private func progress(of children: [TaskItem]) -> some View {
        let done = children.filter(\.done).count
        return HStack(spacing: 4) {
            GlyphIcon(.listChecks, .small)
            Text("\(done)/\(children.count)").font(Theme.font(.caption, .medium)).monospacedDigit()
        }
        .foregroundStyle(theme.muted).fixedSize().frame(height: CardPill.height).help("\(done) of \(children.count) sub-items done")
        .accessibilityElement(children: .ignore).accessibilityLabel("\(done) of \(children.count) sub-items done")
    }

    private func attachments(_ count: Int) -> some View {
        let label = count == 1 ? "1 attachment" : "\(count) attachments"
        return GlyphIcon(.paperclip, .small).foregroundStyle(theme.muted).frame(height: CardPill.height).help(label)
            .accessibilityElement(children: .ignore).accessibilityLabel(label)
    }
}

/// The card's fill, edge and stripe. The shadow belongs to the fill alone, so
/// tags on the card do not cast one too.
private struct CardSurface: ViewModifier {
    let stripe: Color?
    let shadows: Bool
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.control)
        content
            .background { shape.fill(theme.card).shadow(color: .black.opacity(shadows ? 0.07 : 0), radius: 1, y: 1) }
            .overlay { shape.strokeBorder(theme.line).allowsHitTesting(false) }
            .overlay {
                if theme.isDark {
                    shape.strokeBorder(LinearGradient(colors: [theme.text.opacity(0.08), .clear], startPoint: .top, endPoint: .center))
                        .allowsHitTesting(false)
                }
            }
            .overlay {
                if let stripe {
                    Rectangle().fill(stripe).frame(width: 3).frame(maxWidth: .infinity, alignment: .leading).clipShape(shape).allowsHitTesting(false)
                }
            }
    }
}

/// The neutral shell of a tag on a card. Its content carries the color.
struct CardPill: ViewModifier {
    static var height: CGFloat { Theme.scaled(20) }
    /// Fits beside an avatar in the narrowest lane.
    static var widest: CGFloat { Theme.scaled(140) }
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.small)
        WidthLimit(Self.widest) {
            content.font(Theme.font(.caption, .medium)).lineLimit(1).padding(.horizontal, 6).frame(height: Self.height)
        }
        .background(theme.track, in: shape).overlay { shape.strokeBorder(theme.line).allowsHitTesting(false) }
    }
}

/// Truncates one view in a `FlowLayout`, which gives each view all the width it asks for.
struct WidthLimit: Layout {
    let width: CGFloat
    init(_ width: CGFloat) { self.width = width }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(limited(proposal, subviews)) ?? .zero
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: limited(proposal, subviews))
    }
    private func limited(_ proposal: ProposedViewSize, _ subviews: Subviews) -> ProposedViewSize {
        let ideal = subviews.first?.sizeThatFits(.unspecified).width ?? 0
        return ProposedViewSize(width: min(ideal, width, proposal.width ?? .infinity), height: proposal.height)
    }
}

/// A label with a dot in its own color, which it keeps everywhere.
struct ColorTag: View {
    let text: String
    /// What the color is taken from.
    let name: String
    @Environment(\.theme) private var theme
    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(Mark.named(name).vivid(theme)).frame(width: 5.5, height: 5.5)
            Text(text).foregroundStyle(theme.text.opacity(0.85))
        }
        .modifier(CardPill()).help(text)
        .accessibilityElement(children: .ignore).accessibilityLabel(text)
    }
}

/// The story a sub-item is part of. All of a story's sub-items share a color.
struct ParentTag: View {
    let parent: TaskItem
    @Environment(\.theme) private var theme
    var body: some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 1.5).fill(Mark.named(parent.ticketID).vivid(theme)).frame(width: 6, height: 6)
            Text("\(parent.ticketID) · \(parent.label)").font(Theme.font(.caption)).monospacedDigit().lineLimit(1).foregroundStyle(theme.muted)
        }
        .help("Part of \(parent.ticketID) · \(parent.label)")
        .accessibilityElement(children: .ignore).accessibilityLabel("Part of \(parent.ticketID), \(parent.label)")
    }
}

/// Marks a task that waits for another one.
struct BlockedMark: View {
    /// Off where there is only room for the icon.
    var showsName = true
    @Environment(\.theme) private var theme
    var body: some View {
        HStack(spacing: 4) {
            GlyphIcon(.ban, .small)
            if showsName { Text("Blocked").font(Theme.font(.caption, .medium)) }
        }
        .foregroundStyle(Mark.amber.color(theme)).padding(.horizontal, showsName ? 6 : 4).frame(height: CardPill.height)
        .background(Mark.amber.soft(theme), in: RoundedRectangle(cornerRadius: Theme.Radius.small)).fixedSize().help("Blocked")
        .accessibilityElement(children: .ignore).accessibilityLabel("Blocked")
    }
}

/// The name above a board lane. Its menu shows while the pointer is in the lane.
struct LaneHeading<Actions: View>: View {
    let status: TaskBoardStatus
    let count: Int
    @ViewBuilder let actions: Actions
    @Environment(\.theme) private var theme
    var body: some View {
        HStack(spacing: 7) {
            StatusMark(status: status)
            Text(status.label).font(Theme.font(.body, .medium)).foregroundStyle(theme.text).lineLimit(1).help(status.name)
            Text("\(count)").font(Theme.font(.caption, .medium)).monospacedDigit().foregroundStyle(theme.muted)
                .padding(.horizontal, 5).frame(minWidth: CardPill.height).frame(height: Theme.scaled(18))
                .background(theme.hover, in: RoundedRectangle(cornerRadius: Theme.Radius.small)).fixedSize()
                .accessibilityLabel(count == 1 ? "1 task" : "\(count) tasks")
            Spacer(minLength: 0)
            actions
        }
        .padding(.leading, 4).frame(height: Theme.Size.listRow)
        .accessibilityElement(children: .contain).accessibilityAddTraits(.isHeader)
    }
}
