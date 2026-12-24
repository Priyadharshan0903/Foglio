import AppKit
import SwiftUI

extension View {
    /// Shows `content` directly below this view, as a menu does: no arrow, a
    /// click elsewhere only closes it, and it may extend past the window.
    func dropdown<Content: View>(isPresented: Binding<Bool>, @ViewBuilder content: () -> Content) -> some View {
        background(DropdownAnchor(isPresented: isPresented, content: content()).accessibilityHidden(true))
    }
}

enum DropdownPlacement {
    static let gap: CGFloat = 4
    /// The top-left corner in screen coordinates (y grows upwards). It opens
    /// below the control, or above it when only that side has room.
    ///
    /// On the right half of the window it lines up with the control's right edge
    /// and opens to the left. Elsewhere it lines up on the left. A caret has no
    /// right edge, so a menu there only turns left when it would leave the window.
    static func topLeft(anchor: NSRect, size: NSSize, screen: NSRect, window: NSRect) -> NSPoint {
        let below = anchor.minY - gap, above = anchor.maxY + gap + size.height
        let top = below - size.height >= screen.minY || above > screen.maxY ? max(below, screen.minY + size.height) : above
        let leading = anchor.minX, trailing = anchor.maxX - size.width
        let opensLeft = leading + size.width > window.maxX || (anchor.width > 2 && anchor.midX > window.midX && trailing >= window.minX)
        return NSPoint(x: max(screen.minX, min(opensLeft ? trailing : leading, screen.maxX - size.width)), y: min(top, screen.maxY))
    }
}

private struct DropdownAnchor<Content: View>: NSViewRepresentable {
    @Binding var isPresented: Bool
    let content: Content

    func makeCoordinator() -> DropdownController { DropdownController() }
    func makeNSView(context: Context) -> NSView { AnchorView() }
    func updateNSView(_ view: NSView, context: Context) {
        let controller = context.coordinator, theme = context.environment.theme
        controller.close = { isPresented = false }
        guard isPresented else { return controller.dismiss() }
        let root = AnyView(content.fixedSize().environment(\.theme, theme).glassPanel(theme, cornerRadius: Theme.Radius.card))
        controller.wanted = true
        // The view may not be in its window yet on the first update.
        DispatchQueue.main.async { controller.show(root, from: view) }
    }
    static func dismantleNSView(_ view: NSView, coordinator: DropdownController) { coordinator.dismiss() }
}

private final class DropdownWindow: NSPanel {
    var onCancel: () -> Void = {}
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onCancel() }
}

@MainActor
final class DropdownController {
    /// Space around the content for its shadow.
    static let margin: CGFloat = 40
    var close: () -> Void = {}
    private var window: DropdownWindow?
    private var monitor: Any?
    private var observers: [NSObjectProtocol] = []
    fileprivate var wanted = false

    fileprivate func show(_ content: AnyView, from anchor: NSView) {
        // Presentation may have ended before this ran.
        guard wanted, let parent = anchor.window else { return }
        let rootView = AnyView(content.onGeometryChange(for: CGSize.self) { $0.size } action: { [weak self, weak anchor] size in
            if let anchor { self?.place(size, from: anchor) }
        }.padding(Self.margin).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading))
        if let host = window?.contentView as? NSHostingView<AnyView> { host.rootView = rootView; return }

        let window = DropdownWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 720), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.isOpaque = false; window.backgroundColor = .clear; window.hasShadow = false
        window.animationBehavior = .none
        window.appearance = parent.appearance
        window.onCancel = { [weak self] in self?.close() }
        let host = NSHostingView(rootView: rootView)
        host.sizingOptions = []
        window.contentView = host
        // Shown once the content has been measured and placed.
        window.alphaValue = 0
        self.window = window
        parent.addChildWindow(window, ordered: .above)
        window.makeKeyAndOrderFront(nil)

        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]) { [weak self] event in
            guard let self, let window = self.window else { return event }
            if event.window === window, let content = window.contentView,
               content.bounds.insetBy(dx: Self.margin, dy: Self.margin).contains(content.convert(event.locationInWindow, from: nil)) { return event }
            // Like a menu, the click that closes it does nothing else.
            if event.type != .scrollWheel { self.close() }
            return nil
        }
        for (name, object) in [(NSWindow.didResignKeyNotification, window), (NSWindow.didResizeNotification, parent)] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.close() }
            })
        }
    }

    private func place(_ size: CGSize, from anchor: NSView) {
        guard let window, let parent = anchor.window, size.width > 0, size.height > 0 else { return }
        let rect = parent.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        let screen = (parent.screen ?? NSScreen.main)?.visibleFrame ?? rect
        let corner = DropdownPlacement.topLeft(anchor: rect, size: size, screen: screen, window: parent.frame)
        window.setFrame(NSRect(x: corner.x, y: corner.y - size.height, width: size.width, height: size.height)
            .insetBy(dx: -Self.margin, dy: -Self.margin), display: true)
        window.alphaValue = 1
    }

    func dismiss() {
        wanted = false
        observers.forEach(NotificationCenter.default.removeObserver); observers = []
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard let window else { return }
        self.window = nil
        let parent = window.parent, hadFocus = window.isKeyWindow
        parent?.removeChildWindow(window)
        window.orderOut(nil)
        if hadFocus { parent?.makeKey() }
    }
}
