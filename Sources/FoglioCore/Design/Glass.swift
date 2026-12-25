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

    /// The highlight behind a selected control. Shapes with the same namespace
    /// flow into each other when the selection moves.
    @ViewBuilder func selectionHighlight(_ theme: Theme, cornerRadius: CGFloat = Theme.Radius.control, in namespace: Namespace.ID) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        background { shape.fill(theme.selected).matchedGeometryEffect(id: "selection", in: namespace) }
    }
}

/// Places one child, growing from `from` to the child's own size. The child is
/// always laid out at full size, so its text never stretches or rewraps.
private struct MorphLayout: Layout {
    var progress: CGFloat
    let from: CGSize?
    let width: CGFloat
    let height: CGFloat?
    var animatableData: CGFloat { get { progress } set { progress = newValue } }

    private var full: ProposedViewSize { ProposedViewSize(width: width, height: height) }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews.first?.sizeThatFits(full) ?? .zero
        let start = from ?? CGSize(width: size.width * 0.96, height: size.height * 0.96)
        return CGSize(width: max(0, start.width + (size.width - start.width) * progress),
                      height: max(0, start.height + (size.height - start.height) * progress))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: CGPoint(x: bounds.midX, y: bounds.minY), anchor: .top, proposal: full)
    }
}

/// A panel that grows out of the control that opened it and returns to it.
struct MorphPanel<Content: View>: View {
    /// Setting this to false plays the return, then calls `onClosed`.
    let presented: Bool
    /// Where it opens from, in window coordinates. Without one it scales in place.
    let source: CGRect?
    let width: CGFloat
    var height: CGFloat?
    /// Distance from the top, or centred when nil. Centring needs a height.
    /// Either way the row with the window controls stays clear.
    var top: CGFloat?
    var cornerRadius: CGFloat = Theme.Radius.panel
    let onBackdrop: () -> Void
    let onClosed: () -> Void
    @ViewBuilder let content: Content
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    private var reduceMotion: Bool { Motion.isReduced(systemReduceMotion) }
    @State private var open = false

    var body: some View {
        GeometryReader { geometry in
            let bounds = geometry.frame(in: .global)
            let width = min(width, bounds.width - 32), height = height.map { min($0, bounds.height - 88) }
            let target = CGPoint(x: (bounds.width - width) / 2, y: top ?? max(44, (bounds.height - (height ?? 0)) / 2))
            let start = source.map { CGPoint(x: $0.minX - bounds.minX, y: $0.minY - bounds.minY) }
                ?? CGPoint(x: target.x + width * 0.02, y: target.y + 6)
            let still = reduceMotion || open
            ZStack(alignment: .topLeading) {
                // Glass separates itself from the page, so it needs little dimming.
                Color.black.opacity(open ? (theme.isDark ? 0.3 : Glass.available ? 0.06 : 0.18) : 0).contentShape(Rectangle())
                    .onTapGesture(perform: onBackdrop).accessibilityHidden(true)
                MorphLayout(progress: still ? 1 : 0, from: source?.size, width: width, height: height) {
                    content.opacity(open ? 1 : 0)
                }
                .glassPanel(theme, cornerRadius: still ? cornerRadius : 8)
                .opacity(open || (source != nil && !reduceMotion) ? 1 : 0)
                .offset(x: still ? target.x : start.x, y: still ? target.y : start.y)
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
