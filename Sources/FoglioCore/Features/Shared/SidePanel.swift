import SwiftUI
import AppKit

extension View {
    /// A panel at the right edge of a page, the width of the task side panel,
    /// for the details of what is selected on it. The page keeps the rest.
    func sidePanel<Item: Identifiable, Panel: View>(item: Item?, width: Binding<CGFloat>, @ViewBuilder panel: @escaping (Item) -> Panel) -> some View {
        modifier(SidePanel(item: item, width: width, panel: panel))
    }
}

private struct SidePanel<Item: Identifiable, Panel: View>: ViewModifier {
    let item: Item?
    @Binding var width: CGFloat
    let panel: (Item) -> Panel

    func body(content: Content) -> some View {
        HStack(spacing: 0) {
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
            if let item {
                HStack(spacing: 0) {
                    ColumnLine()
                    panel(item).id(item.id)
                }
                .frame(width: width).frame(maxHeight: .infinity)
                .overlay(alignment: .leading) { SidePanelResizer(width: $width) }
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .motion(value: item.map { AnyHashable($0.id) })
    }
}

/// The left edge of a side panel, dragged to make the panel wider or narrower.
/// Double-clicking returns it to its usual width.
struct SidePanelResizer: View {
    @Binding var width: CGFloat
    @State private var start: CGFloat?
    @Environment(\.theme) private var theme
    @State private var hovering = false

    var body: some View {
        Rectangle().fill(theme.accent.opacity(hovering || start != nil ? 0.6 : 0)).frame(width: 2)
            .frame(width: 8).contentShape(Rectangle())
            .onHover { inside in
                hovering = inside
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { drag in
                    let from = start ?? width
                    start = from
                    width = AppState.clampedSidePanelWidth(from - drag.translation.width)
                }
                .onEnded { _ in start = nil })
            .onTapGesture(count: 2) { width = AppState.sidePanelWidths.ideal }
            .help("Drag to resize. Double-click for the usual width.")
            .accessibilityElement().accessibilityLabel("Panel width")
            .accessibilityValue("\(Int(width)) points")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: width = AppState.clampedSidePanelWidth(width + 40)
                case .decrement: width = AppState.clampedSidePanelWidth(width - 40)
                @unknown default: break
                }
            }
    }
}
