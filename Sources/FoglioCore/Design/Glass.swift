import SwiftUI

/// Liquid Glass where macOS has it, and the palette's own surfaces elsewhere.
/// Glass is for controls and panels that float over content, never for content.
enum Glass {
    static var available: Bool {
        guard Appearance.current.transparency else { return false }
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) { return true }
        #endif
        return false
    }
}

/// Draws the glass panels inside it together, so they share one light and blend
/// where they come closer than `spacing`.
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 0
    @ViewBuilder let content: Content
    var body: some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *), Glass.available { GlassEffectContainer(spacing: spacing) { content } } else { content }
        #else
        content
        #endif
    }
}

extension View {
    /// A floating panel. The tint keeps text readable over busy content; panels
    /// with little text can let more of the glass through.
    @ViewBuilder func glassPanel(_ theme: Theme, cornerRadius: CGFloat, tint: Double = 0.74) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        #if compiler(>=6.2)
        if #available(macOS 26.0, *), Glass.available {
            // The palette sits above the glass, because the system greys a
            // glass tint when the window is inactive.
            background(theme.raised.opacity(tint)).clipShape(shape).glassEffect(.regular, in: shape)
        } else {
            solidPanel(theme, shape)
        }
        #else
        solidPanel(theme, shape)
        #endif
    }

    private func solidPanel(_ theme: Theme, _ shape: RoundedRectangle) -> some View {
        background(theme.raised).clipShape(shape).overlay { shape.strokeBorder(theme.line) }.shadow(theme.shadowFloat)
    }
}

enum PanelPlacement: Equatable {
    case center(CGSize), trailing(width: CGFloat)

    var isDrawer: Bool { if case .trailing = self { true } else { false } }

    func size(in window: CGSize, inset: CGFloat) -> CGSize {
        switch self {
        // The row with the window controls stays clear.
        case .center(let size): CGSize(width: min(size.width, window.width - 32), height: min(size.height, window.height - 88))
        case .trailing(let width): CGSize(width: min(width, window.width - 2 * inset), height: window.height - 2 * inset)
        }
    }
}

/// A panel over the page: a dialog in the centre, or a drawer that slides in
/// from the right edge and takes the window's full height.
struct OverlayPanel<Content: View>: View {
    let placement: PanelPlacement
    /// Setting this to false plays the return, then calls `onClosed`.
    let presented: Bool
    let onBackdrop: () -> Void
    let onClosed: () -> Void
    @ViewBuilder let content: Content
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    private var reduceMotion: Bool { Motion.isReduced(systemReduceMotion) }
    @State private var open = false

    var body: some View {
        GeometryReader { geometry in
            let still = reduceMotion || open, inset: CGFloat = 8
            let size = placement.size(in: geometry.size, inset: inset), drawer = placement.isDrawer
            ZStack {
                Color.black.opacity(open ? (theme.isDark ? 0.42 : 0.2) : 0).contentShape(Rectangle())
                    .onTapGesture(perform: onBackdrop).accessibilityHidden(true)
                // One view for both placements, so switching keeps the draft inside.
                content.frame(width: size.width, height: size.height)
                    .glassPanel(theme, cornerRadius: Theme.Radius.panel)
                    .scaleEffect(still || drawer ? 1 : 0.97)
                    .padding(drawer ? inset : 0).frame(maxWidth: .infinity, alignment: drawer ? .trailing : .center)
                    .offset(x: still || !drawer ? 0 : size.width + 3 * inset)
                    .opacity(open || (drawer && !reduceMotion) ? 1 : 0)
                    .motion(value: placement)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(presented)
        .onAppear { withAnimation(reduceMotion ? Motion.fade : Motion.move) { open = true } }
        .onChange(of: presented) { _, presented in
            withAnimation(reduceMotion ? Motion.fade : Motion.move, completionCriteria: .logicallyComplete) { open = presented } completion: {
                if !presented { onClosed() }
            }
        }
    }
}
