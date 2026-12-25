import AppKit
import SwiftUI

/// The system menu for a fixed list of choices, opened below a control.
@MainActor
enum NativeMenu {
    static func make(_ options: [DropdownOption], theme: Theme) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
        menu.font = Typo.sansNSFont(Theme.TextSize.body.points)
        for option in options {
            if option.isDivider { menu.addItem(.separator()); continue }
            let target = MenuAction(option.action)
            let key = shortcut(option.hint)
            let item = NSMenuItem(title: option.title, action: #selector(MenuAction.run), keyEquivalent: key.key)
            item.keyEquivalentModifierMask = key.modifiers
            item.target = target
            // The item keeps its target weakly.
            item.representedObject = target
            item.state = option.selected ? .on : .off
            item.isEnabled = option.enabled
            item.image = option.image ?? option.symbol?.image()
            if !option.children.isEmpty { item.submenu = make(option.children, theme: theme) }
            menu.addItem(item)
        }
        return menu
    }

    /// "⇧⌘7" as the menu's own right-aligned shortcut.
    static func shortcut(_ hint: String?) -> (key: String, modifiers: NSEvent.ModifierFlags) {
        var key = "", modifiers: NSEvent.ModifierFlags = []
        for character in hint ?? "" {
            switch character {
            case "⌘": modifiers.insert(.command)
            case "⇧": modifiers.insert(.shift)
            case "⌥": modifiers.insert(.option)
            case "⌃": modifiers.insert(.control)
            case "↩": key = "\r"
            case "⇥": key = "\t"
            case "↑": key = String(UnicodeScalar(NSUpArrowFunctionKey)!)
            case "↓": key = String(UnicodeScalar(NSDownArrowFunctionKey)!)
            default: key.append(character.lowercased())
            }
        }
        return (key, modifiers)
    }

    static func open(_ menu: NSMenu, below view: NSView) {
        guard let window = view.window else { return }
        menu.minimumWidth = view.bounds.width
        // The system draws a menu's edge slightly outside the size it reports.
        let anchor = window.convertToScreen(view.convert(view.bounds, to: nil)).insetBy(dx: 0, dy: -DropdownPlacement.gap)
        let screen = (window.screen ?? NSScreen.main)?.visibleFrame ?? anchor
        let corner = DropdownPlacement.topLeft(anchor: anchor, size: menu.size, screen: screen, window: window.frame)
        menu.popUp(positioning: nil, at: view.convert(window.convertPoint(fromScreen: corner), from: nil), in: view)
    }
}

private final class MenuAction: NSObject {
    private let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }
    @objc func run() { action() }
}

/// Gives a SwiftUI control the AppKit view that a menu opens from.
struct MenuAnchor: NSViewRepresentable {
    final class Reference { weak var view: NSView? }
    let reference: Reference
    func makeNSView(context: Context) -> NSView { let view = AnchorView(); reference.view = view; return view }
    func updateNSView(_ view: NSView, context: Context) { reference.view = view }
}

/// Marks a place in the window without taking clicks.
final class AnchorView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
