import SwiftUI

protocol TableColumn: Hashable {
    var label: String { get }
    var symbol: Glyph { get }
    /// One column has none and takes what is left.
    var width: CGFloat? { get }
}

/// The columns of the task list. Narrow windows drop the ones that are also
/// shown inside the task.
enum TaskTableColumn: CaseIterable, TableColumn {
    case name, summary, project, assignee, due, priority

    static func fitting(_ width: CGFloat, inProject: Bool) -> [TaskTableColumn] {
        allCases.filter { column in
            switch column {
            case .name, .due, .priority: true
            case .assignee: width >= Theme.scaled(680)
            case .project: !inProject && width >= Theme.scaled(760)
            case .summary: width >= Theme.scaled(inProject ? 860 : 1000)
            }
        }
    }

    var label: String {
        switch self {
        case .name: "Task"
        case .summary: "Description"
        case .project: "Project"
        case .assignee: "Assignee"
        case .due: "Due date"
        case .priority: "Priority"
        }
    }
    var symbol: Glyph {
        switch self {
        case .name: .listTodo
        case .summary: .fileText
        case .project: .layers
        case .assignee: .user
        case .due: .calendar
        case .priority: .chart
        }
    }
    var width: CGFloat? {
        switch self {
        case .name: nil
        case .summary: Theme.scaled(230)
        case .project: Theme.scaled(148)
        case .assignee: Theme.scaled(124)
        case .due: Theme.scaled(108)
        case .priority: Theme.scaled(112)
        }
    }
}

/// One line of cells, with a hairline between columns. The stack around each
/// cell keeps the column in place when the task has no value for it.
struct TableLine<Column: TableColumn, Cell: View>: View {
    let columns: [Column]
    @ViewBuilder let cell: (Column) -> Cell
    @Environment(\.theme) private var theme
    var body: some View {
        HStack(spacing: 0) {
            ForEach(columns, id: \.self) { column in
                ZStack(alignment: .leading) { Color.clear; cell(column) }.padding(.horizontal, 12)
                    .frame(minWidth: column.width, maxWidth: column.width ?? .infinity, maxHeight: .infinity, alignment: .leading)
                    .overlay(alignment: .leading) {
                        if column != columns.first { Rectangle().fill(theme.lineSoft).frame(width: 1) }
                    }
            }
        }
    }
}

struct TableHeader<Column: TableColumn>: View {
    let columns: [Column]
    @Environment(\.theme) private var theme
    var body: some View {
        TableLine(columns: columns) { column in
            Label(column.label, icon: column.symbol).font(Theme.font(.label)).foregroundStyle(theme.muted).lineLimit(1)
        }
        .frame(height: Theme.Size.row).background(theme.track)
        .overlay(alignment: .bottom) { Rectangle().fill(theme.line).frame(height: 1) }
        // Each row reads its own values with their names.
        .accessibilityHidden(true)
    }
}

struct TaskTableRow: View {
    let task: TaskItem
    let columns: [TaskTableColumn]
    let store: Store
    let showsProject: Bool
    let animateCompletion: Bool
    @Environment(\.theme) private var theme
    var body: some View {
        TableLine(columns: columns, cell: cell)
            .frame(height: Theme.Size.listRow).hoverHighlight(theme, cornerRadius: 0)
    }

    @ViewBuilder private func cell(_ column: TaskTableColumn) -> some View {
        let project = task.project ?? "", assignee = task.assignee ?? ""
        switch column {
        case .name:
            let children = store.tasks.filter { $0.parentID == task.id }
            let blocked = store.tasks.contains { (task.blockedBy ?? []).contains($0.id) && !$0.done }
            HStack(spacing: 9) {
                TypeMark(kind: task.kind)
                Text(task.ticketID).font(Theme.font(.label)).monospacedDigit().foregroundStyle(theme.muted).lineLimit(1)
                    .frame(minWidth: Theme.scaled(46), alignment: .leading).fixedSize()
                TaskTitle(task: task, theme: theme, font: Theme.font(.body, .medium), lineLimit: 1, animateCompletion: animateCompletion)
                    .layoutPriority(1)
                Spacer(minLength: 0)
                if task.kind.isSubItem, let parent = store.parent(of: task) {
                    TaskChip(text: parent.ticketID, symbol: .cornerUpLeft).fixedSize().help("Part of \(parent.ticketID) · \(parent.label)")
                        .accessibilityElement(children: .ignore).accessibilityLabel("Part of \(parent.ticketID)")
                }
                if blocked {
                    GlyphIcon(.ban).foregroundStyle(theme.attention).help("Blocked")
                        .accessibilityElement(children: .ignore).accessibilityLabel("Blocked")
                }
                if !children.isEmpty {
                    let done = children.filter(\.done).count
                    TaskChip(text: "\(done)/\(children.count)", symbol: .listChecks).fixedSize()
                        .accessibilityElement(children: .ignore).accessibilityLabel("\(done) of \(children.count) sub-items done")
                }
                if showsProject, !project.isEmpty, !columns.contains(.project) {
                    ProjectMark(name: project, store: store).help(project)
                        .accessibilityElement(children: .ignore).accessibilityLabel("Project \(project)")
                }
                if !assignee.isEmpty, !columns.contains(.assignee) { AssigneeMark(name: assignee) }
            }
        case .summary: Text(task.summary).font(Theme.font(.body)).foregroundStyle(theme.muted).lineLimit(1)
        case .project: if !project.isEmpty { ProjectLabel(name: project, store: store) }
        case .assignee:
            if !assignee.isEmpty {
                HStack(spacing: 7) {
                    AssigneeMark(name: assignee, size: Theme.scaled(22))
                    Text(assignee).font(Theme.font(.body)).foregroundStyle(theme.text).lineLimit(1).accessibilityHidden(true)
                }
            }
        case .due: DueLabel(task: task)
        case .priority: if task.taskPriority != .none { PriorityChip(priority: task.taskPriority) }
        }
    }
}
