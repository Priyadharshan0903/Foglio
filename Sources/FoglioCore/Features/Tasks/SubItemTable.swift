import SwiftUI

/// A sub-item's title while it is being changed in its parent's table. The
/// editor holds it, so closing the task can ask about it like any other change.
struct SubItemEdit: Equatable {
    let id: UUID
    var title: String
}

private enum SubItemColumn: CaseIterable, TableColumn {
    case type, key, status, title, assignee
    var label: String {
        switch self {
        case .type: "Type"
        case .key: "Key"
        case .status: "Status"
        case .title: "Title"
        case .assignee: "Assignee"
        }
    }
    var symbol: Glyph {
        switch self {
        case .type: .shapes
        case .key: .link
        case .status: .loading
        case .title: .listTodo
        case .assignee: .user
        }
    }
    var width: CGFloat? {
        switch self {
        case .type: Theme.scaled(122)
        case .key: Theme.scaled(92)
        case .status: Theme.scaled(150)
        case .title: nil
        case .assignee: Theme.scaled(118)
        }
    }
}

/// The subtasks and sub-bugs of a story. Type, status and title change
/// in place and are saved at once; the key opens the item.
struct SubItemTable: View {
    let items: [TaskItem]
    let store: Store
    /// Leaves room for the title in a narrow window.
    let showsAssignee: Bool
    @Binding var edit: SubItemEdit?
    let onCommit: () -> Void
    let onOpen: (TaskItem) -> Void
    let onError: (String?) -> Void
    @Environment(\.theme) private var theme
    @FocusState private var editing: UUID?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.control)
        let columns = SubItemColumn.allCases.filter { $0 != .assignee || showsAssignee }
        VStack(spacing: 0) {
            TableHeader(columns: columns)
            ForEach(items) { item in
                TableLine(columns: columns) { cell($0, item) }.frame(height: Theme.Size.listRow)
                    .overlay(alignment: .bottom) { if item.id != items.last?.id { Rectangle().fill(theme.lineSoft).frame(height: 1) } }
                    .contextMenu { Button("Open") { onOpen(item) } }
            }
        }
        .environment(\.quietFields, true)
        .clipShape(shape).overlay { shape.strokeBorder(theme.line).allowsHitTesting(false) }
        .onChange(of: editing) { old, new in if let old, new == nil, edit?.id == old { onCommit() } }
    }

    @ViewBuilder private func cell(_ column: SubItemColumn, _ item: TaskItem) -> some View {
        switch column {
        case .type:
            ThemedDropdown(title: "Type of \(item.ticketID)", theme: theme, value: item.kind.label, image: item.kind.image,
                           options: TaskKind.choices(subItems: true).map { kind in
                DropdownOption(kind.label, image: kind.image, selected: kind == item.kind) {
                    onError(store.failure { var updated = item; updated.setType(kind.type); store.update(updated) })
                }
            }).padding(.leading, -8)
        case .key:
            Button { onOpen(item) } label: {
                Text(item.ticketID).font(Theme.font(.label, .medium)).monospacedDigit().foregroundStyle(theme.accentDeep).lineLimit(1)
                    .contentShape(Rectangle())
            }.buttonStyle(.flat).help("Open \(item.ticketID)").accessibilityLabel("Open \(item.ticketID), \(item.label)")
        case .status:
            let status = store.status(for: item)
            ThemedDropdown(title: "Status of \(item.ticketID)", theme: theme, value: status.name, image: status.image(theme),
                           options: store.statuses.map { choice in
                DropdownOption(choice.name, image: choice.image(theme), selected: choice.id == status.id) {
                    onError(store.failure { store.setStatus(taskId: item.id, statusID: choice.id) })
                }
            }).padding(.leading, -8)
        case .title: title(item)
        case .assignee:
            if let name = item.assignee, !name.isEmpty {
                HStack(spacing: 7) {
                    AssigneeMark(name: name)
                    Text(name).font(Theme.font(.label)).foregroundStyle(theme.text).lineLimit(1).accessibilityHidden(true)
                }
            }
        }
    }

    @ViewBuilder private func title(_ item: TaskItem) -> some View {
        if edit?.id == item.id {
            TextField("Title", text: Binding(get: { edit?.title ?? "" }, set: { edit?.title = $0 }))
                .textFieldStyle(.plain).font(Theme.font(.body)).foregroundStyle(theme.text)
                .focused($editing, equals: item.id).onAppear { editing = item.id }
                .onSubmit(onCommit).onExitCommand { edit = nil }
                .accessibilityLabel("Title of \(item.ticketID)")
        } else {
            Button {
                if edit != nil { onCommit() }
                if edit == nil { edit = SubItemEdit(id: item.id, title: item.label) }
            } label: {
                Text(item.label).font(Theme.font(.body)).strikethrough(item.done).lineLimit(1)
                    .foregroundStyle(item.done ? theme.muted : theme.text)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.flat).help("Edit the title").accessibilityLabel("Edit title, \(item.label)")
        }
    }
}
