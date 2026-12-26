#if FOGLIO_DEV
import AppKit
import SwiftUI

/// A comment's Markdown, drawn like a note but only for reading. The text can be selected.
struct CommentText: NSViewRepresentable {
    let markdown: String
    @Environment(\.theme) private var theme

    final class Coordinator { var drawn: (markdown: String, theme: Theme, look: Appearance)? }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSTextView {
        let view = CommentTextView()
        view.isEditable = false
        view.isSelectable = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.isVerticallyResizable = false
        view.textContainer?.replaceLayoutManager(NoteChecklistLayoutManager())
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.setAccessibilityLabel("Comment")
        return view
    }

    func updateNSView(_ view: NSTextView, context: Context) {
        let wanted = (markdown, theme, Appearance.current)
        if let drawn = context.coordinator.drawn, drawn == wanted { return }
        context.coordinator.drawn = wanted
        if let manager = view.layoutManager as? NoteChecklistLayoutManager {
            manager.accent = NSColor(theme.accent)
            manager.checkmarkInk = NSColor(theme.onAccent)
            manager.outline = NSColor(theme.muted)
            manager.codeBackground = NSColor(theme.codeBg)
        }
        view.linkTextAttributes = [.foregroundColor: NSColor(theme.accentDeep), .underlineStyle: NSUnderlineStyle.single.rawValue, .cursor: NSCursor.pointingHand]
        view.selectedTextAttributes = [.backgroundColor: NSColor(theme.accent).withAlphaComponent(0.22), .foregroundColor: NSColor(theme.text)]
        // Without a folder, a path to an attachment stays text. The file is on another Mac.
        view.textStorage?.setAttributedString(NoteDocument.decode(markdown, color: NSColor(theme.text)))
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: NSTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0, let container = view.textContainer, let manager = view.layoutManager else { return nil }
        container.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
        manager.ensureLayout(for: container)
        return CGSize(width: width, height: manager.usedRect(for: container).height.rounded(.up))
    }
}

/// Clicking a comment must not take the scroll wheel or Escape away from the task around it.
private final class CommentTextView: NSTextView {
    override func scrollWheel(with event: NSEvent) { nextResponder?.scrollWheel(with: event) }
    override func cancelOperation(_ sender: Any?) { window?.makeFirstResponder(nil) }
}
#endif
