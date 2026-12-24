import AppKit
import SwiftUI

/// Makes the empty parts of a header act like the native title bar: drag to
/// move the window, double-click for the action chosen in System Settings.
struct TitleBarArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Area() }
    func updateNSView(_ view: NSView, context: Context) {}

    enum DoubleClick: Equatable {
        case zoom, minimize, nothing
        /// "Fill" and "Maximize" are both the zoom button's action.
        init(preference: String?) {
            switch preference {
            case "Minimize": self = .minimize
            case "None", "No Action": self = .nothing
            default: self = .zoom
            }
        }
    }

    private final class Area: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            guard event.clickCount == 2 else { window.performDrag(with: event); return }
            switch DoubleClick(preference: UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick")) {
            case .zoom: window.performZoom(nil)
            case .minimize: window.performMiniaturize(nil)
            case .nothing: break
            }
        }
    }
}
