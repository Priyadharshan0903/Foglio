import SwiftUI

/// Tasks linked to the open one, grouped by how they relate. Links are part of
/// the draft and are saved with it; a linked task's status changes at once.
struct LinkedItems: View {
    let taskID: UUID
    let store: Store
    @Binding var links: TaskLinks
    @Binding var adding: Bool
    let onOpen: (TaskItem) -> Void
    let onError: (String?) -> Void
    @State private var kind = TaskLinkKind.blockedBy
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Linked items").font(Theme.font(.heading, .medium)).foregroundStyle(theme.text).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button { Motion.perform { adding.toggle() } } label: {
                    GlyphIcon(adding ? .x : .plus).foregroundStyle(theme.muted)
                        .iconButtonFrame().hoverHighlight(theme, cornerRadius: Theme.Radius.small)
                }.buttonStyle(.flat).help(adding ? "Hide the link fields" : "Link an item")
                    .accessibilityLabel(adding ? "Hide the link fields" : "Link an item")
            }
            if adding { addRow }
            ForEach(TaskLinkKind.allCases) { kind in
                let items = store.manuallyOrderedTasks.filter { links[kind].contains($0.id) }
                if !items.isEmpty { group(kind, items) }
            }
        }
    }

    private var addRow: some View {
        HStack(spacing: 8) {
            ThemedDropdown(title: "Relation", theme: theme, value: kind.label, field: true, options: TaskLinkKind.allCases.map { value in
                DropdownOption(value.label, selected: value == kind) { kind = value }
            }).frame(width: Theme.scaled(170))
            ThemedDropdown(title: "Item to link", theme: theme, value: "Search for items", symbol: .search, field: true, placeholder: true,
                           search: "Find by title or ID", options: store.manuallyOrderedTasks.filter { $0.id != taskID && !links[kind].contains($0.id) }.map { item in
                DropdownOption(item.ticketID + " · " + item.label, image: item.kind.image) { Motion.perform { links.set(kind, item.id) } }
            })
        }.environment(\.quietFields, false)
    }

    private func group(_ kind: TaskLinkKind, _ items: [TaskItem]) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.control)
        return VStack(alignment: .leading, spacing: 6) {
            Text(kind.label).font(Theme.font(.label)).foregroundStyle(theme.muted)
            VStack(spacing: 0) {
                ForEach(items) { item in
                    row(item, in: kind).overlay(alignment: .bottom) {
                        if item.id != items.last?.id { Rectangle().fill(theme.lineSoft).frame(height: 1) }
                    }
                }
            }.clipShape(shape).overlay { shape.strokeBorder(theme.line).allowsHitTesting(false) }
        }.padding(.top, 4)
    }

    private func row(_ item: TaskItem, in kind: TaskLinkKind) -> some View {
        HStack(spacing: 9) {
            Button { onOpen(item) } label: {
                HStack(spacing: 9) {
                    TypeMark(kind: item.kind)
                    Text(item.ticketID).font(Theme.font(.label, .medium)).monospacedDigit().strikethrough(item.done)
                        .foregroundStyle(theme.accentDeep).fixedSize()
                    Text(item.label).font(Theme.font(.body)).foregroundStyle(item.done ? theme.muted : theme.text).lineLimit(1)
                    Spacer(minLength: 0)
                }.frame(maxHeight: .infinity).contentShape(Rectangle())
            }.buttonStyle(.flat).help("Open \(item.ticketID) · \(item.label)")
            if item.taskPriority != .none { PriorityMark(priority: item.taskPriority) }
            if let name = item.assignee, !name.isEmpty { AssigneeMark(name: name) }
            StatusDropdown(item: item, store: store, onError: onError)
            Button { Motion.perform { links[kind].remove(item.id) } } label: {
                GlyphIcon(.x, .small).foregroundStyle(theme.muted).iconButtonFrame().hoverHighlight(theme, cornerRadius: Theme.Radius.small)
            }.buttonStyle(.flat).help("Remove the link").accessibilityLabel("Remove the link to \(item.ticketID)")
        }
        .padding(.leading, 12).padding(.trailing, 4).frame(height: Theme.Size.listRow)
        .hoverHighlight(theme, cornerRadius: 0)
    }
}

/// Changes a listed task's status in place.
struct StatusDropdown: View {
    let item: TaskItem
    let store: Store
    var tinted = true
    var iconOnly = false
    let onError: (String?) -> Void
    @Environment(\.theme) private var theme
    var body: some View {
        let status = store.status(for: item)
        ThemedDropdown(title: "Status of \(item.ticketID)", theme: theme, value: status.name, image: status.image(theme),
                       tint: tinted ? status.color(theme) : nil, iconOnly: iconOnly, options: store.statuses.map { choice in
            DropdownOption(choice.name, image: choice.image(theme), selected: choice.id == status.id) {
                onError(store.failure { store.setStatus(taskId: item.id, statusID: choice.id) })
            }
        }).fixedSize()
    }
}
