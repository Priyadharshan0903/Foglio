import AppKit

/// Builds the menu bar.
///
/// This isn't decoration: without an Edit menu, macOS gives text views no
/// ⌘C/⌘V/⌘X/⌘A/⌘Z at all, so the note editor would be unusable. The items below
/// use the standard responder-chain selectors, so they apply to whichever text
/// view is focused without any wiring.
@MainActor
enum MainMenu {
    static func install(
        onQuickCapture: @escaping () -> Void,
        onNewNote: @escaping () -> Void,
        onTasks: @escaping () -> Void,
        onFind: @escaping () -> Void,
        onSearch: @escaping () -> Void,
        onSection: @escaping (Int) -> Void,
        onToggleSidebar: @escaping () -> Void,
        onSettings: @escaping () -> Void,
        onToggleSource: @escaping () -> Void
    ) {
        let main = NSMenu()

        // MARK: App
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Foglio", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(action(title: "Settings…", key: ",", modifiers: .command, handler: onSettings))
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Foglio", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = NSMenuItem(title: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(hideOthers)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Foglio", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        // MARK: File
        let fileItem = NSMenuItem()
        let fileMenu = NSMenu(title: "File")
        fileMenu.addItem(action(title: "New Note", key: "n", modifiers: .command, handler: onNewNote))
        fileMenu.addItem(action(title: "Quick Capture", key: " ", modifiers: [.command, .shift], handler: onQuickCapture))
        fileMenu.addItem(.separator())
        let close = NSMenuItem(title: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileMenu.addItem(close)
        fileItem.submenu = fileMenu
        main.addItem(fileItem)

        // MARK: Edit — standard selectors, resolved through the responder chain.
        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redo)
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        let plain = NSMenuItem(title: "Paste and Match Style", action: #selector(NSTextView.pasteAsPlainText(_:)), keyEquivalent: "v")
        plain.keyEquivalentModifierMask = [.command, .option, .shift]
        editMenu.addItem(plain)
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenu.addItem(.separator())
        editMenu.addItem(action(title: "Find…", key: "f", modifiers: .command, handler: onFind))
        for (title, key, modifiers, tag) in [("Find Next", "g", NSEvent.ModifierFlags.command, NSTextFinder.Action.nextMatch),
                                             ("Find Previous", "g", [.command, .shift], .previousMatch)] {
            let item = NSMenuItem(title: title, action: #selector(NSTextView.performTextFinderAction(_:)), keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers; item.tag = tag.rawValue
            editMenu.addItem(item)
        }
        editMenu.addItem(action(title: "Search Everything…", key: "f", modifiers: [.command, .shift], handler: onSearch))
        editMenu.addItem(action(title: "Insert Link…", key: "k", modifiers: .command) {
            if let editor = NSApp.keyWindow?.firstResponder as? NoteTextView {
                if ![.codeBlock, .literal].contains(editor.currentStyle) { editor.onLinkRequest?() }
            }
            else { onSearch() }
        })
        editItem.submenu = editMenu
        main.addItem(editItem)

        // MARK: View
        let viewItem = NSMenuItem()
        let viewMenu = NSMenu(title: "View")
        for (index, section) in Section.primaryItems.enumerated() {
            viewMenu.addItem(action(title: section.label, key: "\(index + 1)", modifiers: .command) { onSection(index) })
        }
        viewMenu.addItem(.separator())
        viewMenu.addItem(action(title: "Toggle Sidebar", key: "s", modifiers: [.command, .control], handler: onToggleSidebar))
        viewMenu.addItem(action(title: "Show Tasks", key: "t", modifiers: [.command, .shift], handler: onTasks))
        viewMenu.addItem(
            action(title: "Markdown Source", key: "m", modifiers: [.command, .shift], handler: onToggleSource)
        )
        viewItem.submenu = viewMenu
        main.addItem(viewItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowItem.submenu = windowMenu
        main.addItem(windowItem)
        NSApp.windowsMenu = windowMenu
        NSApp.mainMenu = main
    }

    /// A menu item backed by a closure rather than a selector.
    private static func action(
        title: String,
        key: String,
        modifiers: NSEvent.ModifierFlags,
        handler: @escaping () -> Void
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(ClosureTarget.fire), keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        let target = ClosureTarget(handler)
        item.target = target
        item.representedObject = target // keeps the target alive
        return item
    }
}

private final class ClosureTarget: NSObject {
    private let handler: () -> Void
    init(_ handler: @escaping () -> Void) { self.handler = handler }
    @objc func fire() { handler() }
}
