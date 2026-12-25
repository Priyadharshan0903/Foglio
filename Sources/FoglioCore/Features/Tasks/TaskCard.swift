import SwiftUI

/// A task on the board: its title, what it belongs to, then its key and facts
/// in one line.
struct TaskCard: View {
    let task: TaskItem
    let store: Store
    /// Inside a project, its name is already in the page title.
    let showsProject: Bool
    let shadows: Bool
    let animateCompletion: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.control)
        let blocked = store.tasks.contains { (task.blockedBy ?? []).contains($0.id) && !$0.done }
        let children = store.tasks.filter { $0.parentID == task.id }
        let subItems = (done: children.filter(\.done).count, total: children.count)
        VStack(alignment: .leading, spacing: Theme.spaced(8)) {
            TaskTitle(task: task, theme: theme, font: Theme.font(.document), lineLimit: 3, animateCompletion: animateCompletion)
            tags
            PullRequestLine(pullRequests: store.pullRequests[task.id] ?? [])
            // Drops the least important facts first when a lane is narrow.
            ViewThatFits(in: .horizontal) {
                facts(blocked: blocked, subItems: subItems, files: true, estimate: true)
                facts(blocked: blocked, subItems: subItems, files: false, estimate: true)
                facts(blocked: blocked, subItems: subItems, files: false, estimate: false)
            }.frame(height: Theme.scaled(24))
        }
        .padding(Theme.spaced(12)).frame(maxWidth: .infinity, alignment: .leading)
        .background(blocked ? Mark.amber.soft(theme).opacity(0.5) : .clear, in: shape).background(theme.card, in: shape)
        .overlay { shape.strokeBorder(theme.line) }
        .shadow(color: .black.opacity(shadows ? 0.07 : 0), radius: 1, y: 1)
        .hoverHighlight(theme, cornerRadius: Theme.Radius.control)
    }

    @ViewBuilder private var tags: some View {
        let project = showsProject ? task.project ?? "" : "", labels = task.labels ?? []
        let parent = task.kind.isSubItem ? store.parent(of: task) : nil
        if let parent { ParentTag(parent: parent) }
        if !project.isEmpty || !labels.isEmpty || task.dueDate != nil {
            FlowLayout(spacing: 6, lineSpacing: 6) {
                ForEach(labels, id: \.self) { ColorTag(text: $0, name: $0) }
                DueLabel(task: task, chip: true)
                if !project.isEmpty { ProjectLabel(name: project, store: store).frame(height: ColorTag.height) }
            }
        }
    }

    private func facts(blocked: Bool, subItems: (done: Int, total: Int), files showsFiles: Bool, estimate showsEstimate: Bool) -> some View {
        let files = task.attachments?.count ?? 0
        return HStack(spacing: 7) {
            TypeMark(kind: task.kind)
            Text(task.ticketID).font(Theme.font(.caption, .semibold)).monospacedDigit().strikethrough(task.done).foregroundStyle(theme.muted).fixedSize()
            Spacer(minLength: 0)
            if blocked {
                GlyphIcon(.flag, .small).foregroundStyle(theme.attention).help("Blocked")
                    .accessibilityElement(children: .ignore).accessibilityLabel("Blocked")
            }
            if showsEstimate, let points = task.estimate {
                Text("\(points)").font(Theme.font(.caption, .medium)).monospacedDigit().foregroundStyle(theme.text)
                    .padding(.horizontal, 6).frame(minWidth: Theme.scaled(20)).frame(height: Theme.scaled(17))
                    .background(theme.selected, in: Capsule()).fixedSize().help(points == 1 ? "1 point" : "\(points) points")
                    .accessibilityElement(children: .ignore).accessibilityLabel(points == 1 ? "1 point" : "\(points) points")
            }
            if showsFiles, files > 0 {
                let label = files == 1 ? "1 attachment" : "\(files) attachments"
                GlyphIcon(.paperclip, .small).foregroundStyle(theme.muted).help(label)
                    .accessibilityElement(children: .ignore).accessibilityLabel(label)
            }
            if subItems.total > 0 {
                HStack(spacing: 3) { GlyphIcon(.listChecks, .small); Text("\(subItems.done)/\(subItems.total)").font(Theme.font(.caption, .medium)).monospacedDigit() }
                    .foregroundStyle(theme.muted).fixedSize().help("\(subItems.done) of \(subItems.total) sub-items done")
                    .accessibilityElement(children: .ignore).accessibilityLabel("\(subItems.done) of \(subItems.total) sub-items done")
            }
            if task.taskPriority != .none { PriorityMark(priority: task.taskPriority) }
            if let name = task.assignee, !name.isEmpty { AssigneeMark(name: name, size: Theme.scaled(24)) }
        }
    }
}

/// A label on its own pastel color, which it keeps everywhere.
struct ColorTag: View {
    static var height: CGFloat { Theme.scaled(18) }
    let text: String
    /// What the color is taken from.
    let name: String
    @Environment(\.theme) private var theme
    var body: some View {
        let mark = Mark.named(name)
        Text(text).font(Theme.font(.micro, .semibold)).textCase(.uppercase).monospacedDigit().lineLimit(1).foregroundStyle(mark.color(theme))
            .padding(.horizontal, 5).frame(height: Self.height)
            .background(mark.soft(theme), in: RoundedRectangle(cornerRadius: Theme.Radius.small * 0.6))
            .accessibilityElement(children: .ignore).accessibilityLabel(text)
    }
}

/// The story a sub-item is part of. All of a story's sub-items share a color.
struct ParentTag: View {
    let parent: TaskItem
    var body: some View {
        ColorTag(text: "\(parent.ticketID) \(parent.label)", name: parent.ticketID)
            .help("Part of \(parent.ticketID) · \(parent.label)").accessibilityLabel("Part of \(parent.ticketID), \(parent.label)")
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
            Text(status.label).font(Theme.font(.caption, .semibold)).textCase(.uppercase).foregroundStyle(theme.text.opacity(0.8)).lineLimit(1).help(status.name)
            Text("\(count)").font(Theme.font(.caption, .medium)).monospacedDigit().foregroundStyle(theme.muted).fixedSize()
                .accessibilityLabel(count == 1 ? "1 task" : "\(count) tasks")
            Spacer(minLength: 0)
            actions
        }
        .padding(.leading, 9).frame(height: Theme.Size.listRow)
        .accessibilityElement(children: .contain).accessibilityAddTraits(.isHeader)
    }
}
