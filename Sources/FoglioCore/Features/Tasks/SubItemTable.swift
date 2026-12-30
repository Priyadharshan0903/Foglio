import SwiftUI

/// A sub-item's title while it is being changed in its parent's table. The
/// editor holds it, so closing the task can ask about it like any other change.
struct SubItemEdit: Equatable {
    let id: UUID
    var title: String
}

enum SubItemColumn: TableColumn {
    case type, typeIcon, key, status, statusIcon, title, assignee
    static let wide = [type, key, status, title, assignee]
    /// Only icons for the type and status, so the title stays readable in the side panel.
    static let narrow = [typeIcon, key, statusIcon, title]
    var label: String {
        switch self {
        case .type: "Type"
        case .key: "Key"
        case .status: "Status"
        case .title: "Title"
        case .assignee: "Assignee"
        case .typeIcon, .statusIcon: ""
        }
    }
    var symbol: Glyph {
        switch self {
        case .type, .typeIcon: .shapes
        case .key: .link
        case .status, .statusIcon: .loading
        case .title: .listTodo
        case .assignee: .user
        }
    }
    var width: CGFloat? {
        switch self {
        case .type: Theme.scaled(132)
        case .key: Theme.scaled(92)
        case .status: Theme.scaled(150)
        case .title: nil
        case .assignee: Theme.scaled(118)
        case .typeIcon, .statusIcon: Theme.scaled(44)
        }
    }
}

/// The subtasks and sub-bugs of a story. Type, status and title change
/// in place and are saved at once; the key opens the item.
struct SubItemTable: View {
    let items: [TaskItem]
    let store: Store
    /// Without it, titles can take two lines and the type and status are only icons.
    let wide: Bool
    @Binding var edit: SubItemEdit?
    let onCommit: () -> Void
    let onOpen: (TaskItem) -> Void
    let onError: (String?) -> Void
    @Environment(\.theme) private var theme
    @FocusState private var editing: UUID?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.control)
        let columns = wide ? SubItemColumn.wide : SubItemColumn.narrow
        VStack(spacing: 0) {
            TableHeader(columns: columns)
            ForEach(items) { item in
                TableLine(columns: columns) { cell($0, item) }
                    .frame(minHeight: Theme.Size.listRow, maxHeight: wide ? Theme.Size.listRow : nil).fixedSize(horizontal: false, vertical: true)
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
        case .type, .typeIcon:
            ThemedDropdown(title: "Type of \(item.ticketID)", theme: theme, value: item.kind.label, image: item.kind.image,
                           iconOnly: column == .typeIcon, options: TaskKind.choices(subItems: true).map { kind in
                DropdownOption(kind.label, image: kind.image, selected: kind == item.kind) {
                    onError(store.failure { var updated = item; updated.setType(kind.type); store.update(updated) })
                }
            }).padding(.leading, -8)
        case .key:
            Button { onOpen(item) } label: {
                Text(item.ticketID).font(Theme.font(.label, .medium)).monospacedDigit().foregroundStyle(theme.accentDeep).lineLimit(1)
                    .contentShape(Rectangle())
            }.buttonStyle(.flat).help("Open \(item.ticketID)").accessibilityLabel("Open \(item.ticketID), \(item.label)")
        case .status, .statusIcon:
            StatusDropdown(item: item, store: store, tinted: false, iconOnly: column == .statusIcon, onError: onError).padding(.leading, -8)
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
                Text(item.label).font(Theme.font(.body)).strikethrough(item.done).lineLimit(wide ? 1 : 2)
                    .multilineTextAlignment(.leading).padding(.vertical, wide ? 0 : 7)
                    .foregroundStyle(item.done ? theme.muted : theme.text)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.flat).help("Edit the title · \(item.label)").accessibilityLabel("Edit title, \(item.label)")
        }
    }
}
