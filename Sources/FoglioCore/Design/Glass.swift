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

    /// How much of the palette lies over the glass. Each kind of surface has its
    /// own amount at the middle of the setting; busier text needs more.
    enum Film: Double {
        case search = 0.3, control = 0.42, sidebar = 0.7, panel = 0.56, bar = 0.6, reading = 0.78, accent = 0.96
        var opacity: Double {
            guard Glass.available else { return 1 }
            // An accent button keeps its color, because its label depends on it.
            let reach = self == .accent ? 0.04 : 0.7
            return min(max(rawValue + (0.5 - Appearance.current.glassClarity) * reach, 0.05), 0.98)
        }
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
    /// A floating panel. A `docked` one lies flat against the window edge: square,
    /// opaque and without a shadow. Both keep one structure, so a panel can
    /// change between them without losing what is inside.
    @ViewBuilder func glassPanel(_ theme: Theme, cornerRadius: CGFloat, film: Glass.Film = .panel, docked: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: docked ? 0 : cornerRadius, style: .continuous)
        #if compiler(>=6.2)
        if #available(macOS 26.0, *), Glass.available {
            // The palette sits above the glass, because the system greys a
            // glass tint when the window is inactive.
            background(theme.raised.opacity(docked ? 1 : film.opacity)).clipShape(shape).glassEffect(docked ? .identity : .regular, in: shape)
        } else {
            solidPanel(theme, shape, shadow: !docked)
        }
        #else
        solidPanel(theme, shape, shadow: !docked)
        #endif
    }

    /// A control that lies on the page, such as a button. The color sits above
    /// the glass, so its label reads the same in inactive windows.
    @ViewBuilder func glassControl<S: InsettableShape>(_ fill: Color, line: Color, film: Glass.Film = .control, in shape: S) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *), Glass.available {
            background(fill.opacity(film.opacity), in: shape).overlay { shape.strokeBorder(line.opacity(0.7)).allowsHitTesting(false) }
                .glassEffect(.regular.interactive(), in: shape)
        } else {
            background(fill, in: shape).overlay { shape.strokeBorder(line).allowsHitTesting(false) }
        }
        #else
        background(fill, in: shape).overlay { shape.strokeBorder(line).allowsHitTesting(false) }
        #endif
    }

    /// The top of a page, with the content scrolling behind it.
    @ViewBuilder func pageBar<Bar: View>(_ theme: Theme, @ViewBuilder _ bar: () -> Bar) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *), Glass.available {
            scrollEdgeEffectStyle(.soft, for: .top).safeAreaBar(edge: .top, spacing: 0) { bar().background(theme.page.opacity(Glass.Film.bar.opacity)) }
        } else {
            safeAreaInset(edge: .top, spacing: 0) { bar().background(theme.page) }
        }
        #else
        safeAreaInset(edge: .top, spacing: 0) { bar().background(theme.page) }
        #endif
    }

    /// The background of a sheet.
    func sheetSurface(_ theme: Theme) -> some View {
        background(theme.bg.opacity(Glass.Film.reading.opacity)).presentationBackground(.regularMaterial)
            .tint(theme.accentDeep).preferredColorScheme(theme.isDark ? .dark : .light)
    }

    private func solidPanel(_ theme: Theme, _ shape: RoundedRectangle, shadow: Bool = true) -> some View {
        background(theme.raised).clipShape(shape).overlay { shape.strokeBorder(theme.line) }
            .shadow(shadow ? theme.shadowFloat : ShadowSpec(color: .clear, radius: 0, y: 0))
    }
}

/// The desktop, blurred, behind part of the window.
struct DesktopBlur: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar; view.blendingMode = .behindWindow; view.state = .followsWindowActiveState
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

enum PanelPlacement: Equatable {
    case center(CGSize), trailing(width: CGFloat)

    var isDrawer: Bool { if case .trailing = self { true } else { false } }

    func size(in window: CGSize) -> CGSize {
        switch self {
        // The row with the window controls stays clear.
        case .center(let size): CGSize(width: min(size.width, window.width - 32), height: min(size.height, window.height - 88))
        case .trailing(let width): CGSize(width: min(width, window.width), height: window.height)
        }
    }
}

/// A dialog in the centre, or a side panel that slides in from the right edge
/// and takes the window's full height. The side panel lies over the page without
/// resizing it; when the window has room, the page around it stays usable.
struct OverlayPanel<Content: View>: View {
    let placement: PanelPlacement
    /// Setting this to false plays the return, then calls `onClosed`.
    let presented: Bool
    var besidePage = false
    let onBackdrop: () -> Void
    let onClosed: () -> Void
    @ViewBuilder let content: Content
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    private var reduceMotion: Bool { Motion.isReduced(systemReduceMotion) }
    @State private var open = false

    var body: some View {
        GeometryReader { geometry in
            let still = reduceMotion || open
            let size = placement.size(in: geometry.size), drawer = placement.isDrawer, beside = drawer && besidePage
            ZStack {
                Color.black.opacity(open && !beside ? (theme.isDark ? (drawer ? 0.28 : 0.42) : (drawer ? 0.1 : 0.2)) : 0)
                    .contentShape(Rectangle()).onTapGesture(perform: onBackdrop)
                    .allowsHitTesting(!beside).accessibilityHidden(true)
                // One view for both placements, so switching keeps the draft inside.
                content.frame(width: size.width, height: size.height)
                    .glassPanel(theme, cornerRadius: Theme.Radius.panel, film: .reading, docked: drawer)
                    .overlay(alignment: .leading) { Rectangle().fill(theme.line).frame(width: drawer ? 1 : 0).allowsHitTesting(false) }
                    .shadow(color: .black.opacity(drawer ? (theme.isDark ? 0.4 : beside ? 0.1 : 0.12) : 0), radius: 16)
                    .scaleEffect(still || drawer ? 1 : 0.97)
                    .frame(maxWidth: .infinity, alignment: drawer ? .trailing : .center)
                    .offset(x: still || !drawer ? 0 : size.width + 24)
                    .opacity(open || (drawer && !reduceMotion) ? 1 : 0)
                    .motion(value: placement.isDrawer)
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
