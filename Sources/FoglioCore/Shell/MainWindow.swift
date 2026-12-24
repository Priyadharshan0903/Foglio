import AppKit

/// Escape closes the main window once the editor, selection and search have
/// had a chance to consume it. The Dock can reopen the same window.
final class MainWindow: NSWindow {
    /// Return true if the Escape was consumed (e.g. it cleared a search) and
    /// the window should stay open.
    var onCancel: (() -> Bool)?

    override func cancelOperation(_ sender: Any?) {
        if onCancel?() == true { return }
        close()
    }
}
