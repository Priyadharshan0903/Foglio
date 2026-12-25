import SwiftUI

extension View {
    /// A panel at the right edge of a page, the width of the task side panel,
    /// for the details of what is selected on it. The page keeps the rest.
    func sidePanel<Item: Identifiable, Panel: View>(item: Item?, @ViewBuilder panel: @escaping (Item) -> Panel) -> some View {
        modifier(SidePanel(item: item, panel: panel))
    }
}

private struct SidePanel<Item: Identifiable, Panel: View>: ViewModifier {
    let item: Item?
    let panel: (Item) -> Panel

    func body(content: Content) -> some View {
        HStack(spacing: 0) {
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
            if let item {
                HStack(spacing: 0) {
                    ColumnLine()
                    panel(item).id(item.id)
                }
                .frame(width: TaskEditorPanel.width).frame(maxHeight: .infinity)
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .motion(value: item.map { AnyHashable($0.id) })
    }
}
