import AppKit
import SwiftUI

@Observable
final class NoteEditorController {
    weak var textView: NoteTextView?
    var selectedStyle: NoteStyle = .body
    var selectedFormats: Set<InlineFormat> = []
    var hasSelection = false
    var selectionPoint = CGPoint.zero
    var selectedText = ""
    var linkRequested = false
    var codeLanguage = ""
    var slashRequested = false
    var slashPosition = CGPoint.zero
    var errorMessage: String?
    var canUndo = false
    var canRedo = false
    var canDeleteTableRow = false
    var canDeleteTableColumn = false

    func format(_ style: NoteStyle) { textView?.applyStyle(style) }
    func toggleChecklist() { textView?.toggleChecklistAtCaret() }
    func toggle(_ format: InlineFormat) { textView?.toggleInline(format) }
    func insert(_ command: EditorCommand) { textView?.execute(command) }
    func link(label: String, url: String) { textView?.insertLink(label: label, target: url) }
    func undo() { textView?.undo(nil) }
    func redo() { textView?.redo(nil) }
}

/// One native text view provides selection across paragraphs, click-to-place,
/// standard paste, and a single undo history for the entire note.
struct ContinuousNoteEditor: NSViewRepresentable {
    let noteID: UUID
    let markdown: String
    let color: NSColor
    let checklistAccent: NSColor
    let checklistInk: NSColor
    let checklistOutline: NSColor
    let controller: NoteEditorController
    let requestFocus: Bool
    let onChange: (String) -> Void
    let onBlur: () -> Void
    var onFocus: (Bool) -> Void = { _ in }
    var attachmentBaseURL: URL? = nil
    var accessibilityName = "Note text"
    var linkColor: NSColor? = nil
    var codeBackground: NSColor? = nil
    var inset: CGFloat = 28
    /// Off where the page around the editor scrolls instead, such as a task
    /// description. The editor then reports the height of its text.
    var scrolls = true
    var onHeight: (CGFloat) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    /// The view scrolls to its caret while it still has no size, so a note that
    /// is not being written in goes back to its top once it is laid out.
    func makeNSView(context: Context) -> NSScrollView {
        let view = NoteTextView()
        view.delegate = context.coordinator
        view.isRichText = true
        view.isEditable = true
        view.isSelectable = true
        view.isAutomaticLinkDetectionEnabled = true
        view.allowsUndo = true
        view.usesFindBar = true
        view.isIncrementalSearchingEnabled = true
        view.drawsBackground = false
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        view.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        view.textContainerInset = NSSize(width: inset, height: min(20, inset))
        view.textContainer?.lineFragmentPadding = 0
        view.setAccessibilityLabel(accessibilityName)
        view.ink = color
        view.linkTextAttributes = [.foregroundColor: linkColor ?? checklistAccent, .underlineStyle: NSUnderlineStyle.single.rawValue]
        view.selectedTextAttributes = [.backgroundColor: checklistAccent.withAlphaComponent(0.22), .foregroundColor: color]
        view.insertionPointColor = checklistAccent
        view.attachmentBaseURL = attachmentBaseURL
        view.onSlashRequest = { [weak controller] point in
            controller?.slashPosition = point
            controller?.slashRequested = true
        }
        view.onLinkRequest = { [weak controller] in controller?.linkRequested = true }
        view.onEditorError = { [weak controller] in controller?.errorMessage = $0 }
        view.configureChecklists(accent: checklistAccent, ink: checklistInk, outline: checklistOutline)
        (view.layoutManager as? NoteChecklistLayoutManager)?.codeBackground = codeBackground
        view.textStorage?.setAttributedString(NoteDocument.decode(markdown, color: color, baseURL: attachmentBaseURL))
        view.typingAttributes = NoteDocument.attributes(for: .body, color: color)
        view.onFocus = { [weak coordinator = context.coordinator] in coordinator?.parent.onFocus($0) }
        view.onDocumentChange = { [weak coordinator = context.coordinator] in coordinator?.publish() }
        controller.textView = view
        context.coordinator.noteID = noteID
        context.coordinator.lastPublished = markdown
        let scroll = scrolls ? NSScrollView() : PageScrollingView()
        scroll.documentView = view
        scroll.hasVerticalScroller = scrolls
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        context.coordinator.observeScroll(scroll)
        DispatchQueue.main.async {
            context.coordinator.reportHeight()
            if requestFocus {
                view.window?.makeFirstResponder(view)
                view.setSelectedRange(NSRange(location: view.string.utf16.count, length: 0))
            } else { scroll.contentView.scroll(to: view.frame.origin) }
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NoteTextView else { return }
        let coordinator = context.coordinator
        coordinator.parent = self
        controller.textView = view
        view.attachmentBaseURL = attachmentBaseURL
        view.linkTextAttributes = [.foregroundColor: linkColor ?? checklistAccent, .underlineStyle: NSUnderlineStyle.single.rawValue]
        view.selectedTextAttributes = [.backgroundColor: checklistAccent.withAlphaComponent(0.22), .foregroundColor: color]
        view.insertionPointColor = checklistAccent
        view.isEditable = context.environment.isEnabled
        if view.textContainerInset.width != inset { view.textContainerInset.width = inset }
        view.configureChecklists(accent: checklistAccent, ink: checklistInk, outline: checklistOutline)
        (view.layoutManager as? NoteChecklistLayoutManager)?.codeBackground = codeBackground
        if coordinator.noteID != noteID || coordinator.lastPublished != markdown {
            let changedNote = coordinator.noteID != noteID
            view.textStorage?.setAttributedString(NoteDocument.decode(markdown, color: color, baseURL: attachmentBaseURL))
            view.undoManager?.removeAllActions()
            view.setSelectedRange(NSRange(location: 0, length: 0))
            view.typingAttributes = NoteDocument.attributes(for: .body, color: color)
            if changedNote { scroll.contentView.scroll(to: .zero) }
            coordinator.noteID = noteID
            coordinator.lastPublished = markdown
            coordinator.reportHeight()
        }
        let look = Appearance.current
        if coordinator.look != look {
            coordinator.look = look
            view.refreshParagraphs()
            view.refreshInlineAppearance()
            view.typingAttributes = NoteDocument.attributes(for: view.currentStyle, color: color)
        }
        if view.ink != color {
            view.ink = color
            view.textStorage?.addAttribute(.foregroundColor, value: color,
                range: NSRange(location: 0, length: view.string.utf16.count))
            view.refreshInlineAppearance()
            var typing = view.typingAttributes
            typing[.foregroundColor] = color
            view.typingAttributes = InlineMarkdown.appearance(typing)
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ContinuousNoteEditor
        var noteID: UUID?
        var lastPublished = ""
        var look = Appearance.current
        private var scrollObserver: NSObjectProtocol?
        private var frameObserver: NSObjectProtocol?
        private var reportedHeight: CGFloat = -1

        init(_ parent: ContinuousNoteEditor) { self.parent = parent }
        deinit {
            if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) }
            if let frameObserver { NotificationCenter.default.removeObserver(frameObserver) }
        }

        func observeScroll(_ scroll: NSScrollView) {
            scroll.contentView.postsBoundsChangedNotifications = true
            scrollObserver = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main) { [weak self, weak scroll] _ in
                // An editor that does not scroll keeps its text at the top, even
                // when the caret moves past the part that is shown.
                if let self, let scroll, !self.parent.scrolls, scroll.contentView.bounds.origin != .zero {
                    scroll.contentView.scroll(to: .zero)
                }
                self?.refreshSelection()
            }
            // A new width wraps the text again, which changes its height.
            scroll.postsFrameChangedNotifications = true
            frameObserver = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: scroll, queue: .main) { [weak self] _ in
                DispatchQueue.main.async { self?.reportHeight() }
            }
        }

        /// The height of the text and the space above and below it.
        func reportHeight() {
            guard !parent.scrolls, let view = parent.controller.textView, let manager = view.layoutManager, let container = view.textContainer else { return }
            (view.enclosingScrollView as? PageScrollingView)?.pinToTop()
            manager.ensureLayout(for: container)
            let height = (manager.usedRect(for: container).height + 2 * view.textContainerInset.height).rounded(.up)
            guard abs(height - reportedHeight) >= 1 else { return }
            reportedHeight = height
            let report = parent.onHeight
            DispatchQueue.main.async { report(height) }
        }

        func publish() {
            guard let view = parent.controller.textView, let storage = view.textStorage else { return }
            let value = NoteDocument.encode(storage)
            lastPublished = value
            parent.onChange(value)
            refreshSelection()
            reportHeight()
        }

        func textDidChange(_ notification: Notification) { publish() }
        func textDidEndEditing(_ notification: Notification) { parent.onBlur() }

        func textViewDidChangeSelection(_ notification: Notification) {
            refreshSelection()
        }

        private func refreshSelection() {
            guard let view = parent.controller.textView else { return }
            let style = view.currentStyle
            let selection = view.selectedRange()
            let formats = view.currentFormats
            let text = (view.string as NSString).substring(with: selection)
            var point = CGPoint.zero
            if selection.length > 0, let manager = view.layoutManager, let container = view.textContainer {
                let glyphs = manager.glyphRange(forCharacterRange: selection, actualCharacterRange: nil)
                let rect = manager.boundingRect(forGlyphRange: glyphs, in: container)
                point = CGPoint(x: rect.midX + view.textContainerOrigin.x - view.visibleRect.minX,
                                y: rect.minY + view.textContainerOrigin.y - view.visibleRect.minY)
            }
            // Selection notifications can arrive while SwiftUI updates AppKit.
            DispatchQueue.main.async { [weak self, weak view] in
                guard let self, let view, self.parent.controller.textView === view else { return }
                let controller = self.parent.controller
                controller.selectedStyle = style
                controller.codeLanguage = view.currentCode?.language ?? ""
                controller.selectedFormats = formats
                controller.hasSelection = selection.length > 0
                controller.selectedText = text
                controller.selectionPoint = point
                controller.canUndo = view.undoManager?.canUndo == true
                controller.canRedo = view.undoManager?.canRedo == true
                if let storage = view.textStorage, storage.length > 0 {
                    let attrs = storage.attributes(at: min(selection.location, storage.length - 1), effectiveRange: nil)
                    controller.canDeleteTableRow = (attrs[.noteTableRow] as? Int ?? 0) > 0
                    let paragraph = attrs[.paragraphStyle] as? NSParagraphStyle
                    controller.canDeleteTableColumn = ((paragraph?.textBlocks.first as? NSTextTableBlock)?.table.numberOfColumns ?? 0) > 1
                } else {
                    controller.canDeleteTableRow = false
                    controller.canDeleteTableColumn = false
                }
            }
        }
    }
}

final class NoteTextView: NSTextView {
    var ink: NSColor = .labelColor
    var onDocumentChange: (() -> Void)?
    var onFocus: ((Bool) -> Void)?
    var attachmentBaseURL: URL?
    var onLinkRequest: (() -> Void)?
    var onEditorError: ((String) -> Void)?
    var pendingSlash: NSRange?
    var onSlashRequest: ((CGPoint) -> Void)?
    private let noteUndoManager = UndoManager()
    private var lastTyped: TimeInterval = 0

    override func layout() {
        super.layout()
        guard let storage = textStorage, let container = textContainer else { return }
        let width = min(460, container.containerSize.width - container.lineFragmentPadding * 2)
        guard width > 0 else { return }
        var changed = [NSRange]()
        storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            guard let attachment = value as? NSTextAttachment,
                  storage.attribute(.noteImageMarkdown, at: range.location, effectiveRange: nil) != nil,
                  let image = attachment.image, image.size.width > 0, image.size.height > 0 else { return }
            let scale = min(1, min(width / image.size.width, 260 / image.size.height))
            let bounds = NSRect(x: 0, y: -4, width: image.size.width * scale, height: image.size.height * scale)
            if attachment.bounds != bounds { attachment.bounds = bounds; changed.append(range) }
        }
        for range in changed { layoutManager?.invalidateLayout(forCharacterRange: range, actualCharacterRange: nil) }
    }

    func configureChecklists(accent: NSColor, ink: NSColor, outline: NSColor) {
        if !(layoutManager is NoteChecklistLayoutManager) {
            textContainer?.replaceLayoutManager(NoteChecklistLayoutManager())
        }
        guard let manager = layoutManager as? NoteChecklistLayoutManager else { return }
        manager.accent = accent
        manager.checkmarkInk = ink
        manager.outline = outline
        needsDisplay = true
    }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        onFocus?(true)
        return true
    }
    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        onFocus?(false)
        return true
    }

    // The window's undo manager is shared by all responders. A note needs its
    // own history so switching notes cannot undo text in a different document.
    override var undoManager: UndoManager? { noteUndoManager }

    // The menu commands would otherwise reach the window, which only knows its
    // own history.
    @objc func undo(_ sender: Any?) { step(noteUndoManager.canUndo) { noteUndoManager.undo() } }
    @objc func redo(_ sender: Any?) { step(noteUndoManager.canRedo) { noteUndoManager.redo() } }
    private func step(_ possible: Bool, _ change: () -> Void) {
        breakUndoCoalescing()
        guard possible else { return }
        change()
        matchTypingToCaret()
        scrollRangeToVisible(selectedRange())
    }
    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        switch item.action {
        case #selector(undo(_:)): noteUndoManager.canUndo
        case #selector(redo(_:)): noteUndoManager.canRedo
        default: super.validateUserInterfaceItem(item)
        }
    }

    /// The next typed character continues the paragraph the caret is in.
    private func matchTypingToCaret() {
        guard let storage = textStorage, storage.length > 0 else { return }
        let caret = selectedRange().location
        let paragraph = (string as NSString).paragraphRange(for: NSRange(location: caret, length: 0))
        guard paragraph.length > 0 else { return typingAttributes = NoteDocument.attributes(for: .body, color: ink) }
        var attrs = storage.attributes(at: max(paragraph.location, min(caret, storage.length) - 1), effectiveRange: nil)
        for key in [NSAttributedString.Key.notePrefix, .noteInlineSource, .noteInlineCanonical] { attrs.removeValue(forKey: key) }
        typingAttributes = attrs
    }

    var currentStyle: NoteStyle {
        guard let storage = textStorage, storage.length > 0 else { return .body }
        if selectedRange().location == storage.length, string.hasSuffix("\n"),
           typingAttributes[.noteStyle] as? String == NoteStyle.body.rawValue { return .body }
        let location = min(selectedRange().location, storage.length - 1)
        return NoteStyle(rawValue: storage.attribute(.noteStyle, at: location, effectiveRange: nil) as? String ?? "") ?? .body
    }

    /// Apply to selected paragraphs using a normal text replacement so the
    /// operation participates in native undo along with typing.
    func applyStyle(_ style: NoteStyle) {
        guard currentStyle != .table else { return }
        window?.makeFirstResponder(self)
        let ns = string as NSString
        let selection = selectedRange()
        let range = ns.paragraphRange(for: selection)
        // Counted from the end, because markers are added and removed at the start.
        let tail = max(0, range.upperBound - selection.upperBound)
        let multiline = ns.substring(with: selection).contains("\n")
        let existing = attributedSubstring(forProposedRange: range, actualRange: nil)
            ?? NSAttributedString(string: "")
        let replacement = NSMutableAttributedString(string: "")
        let lines = existing.string.components(separatedBy: "\n")
        var offset = 0
        for (index, line) in lines.enumerated() {
            if index == lines.count - 1 && line.isEmpty && range.length > 0 { break }
            let content = NSMutableAttributedString(attributedString: existing.attributedSubstring(from: NSRange(location: offset, length: line.utf16.count)))
            offset += line.utf16.count + 1
            if let marker = NoteDocument.prefixMatch("^(• |[☐☑][ \\t]|[0-9]{1,9}[.)] )", in: content.string) {
                content.deleteCharacters(in: NSRange(location: 0, length: marker.utf16.count))
            }
            let level = !style.isList || content.length == 0 ? 0 : content.attribute(.noteLevel, at: 0, effectiveRange: nil) as? Int ?? 0
            let attrs = NoteDocument.attributes(for: style, color: ink, level: level)
            for key in [NSAttributedString.Key.notePrefix, .noteLevel, .noteIndent, .noteInlineSource, .noteInlineCanonical,
                        .noteCodeID, .noteCodeFence, .noteCodeClose, .noteCodeBodyLines] {
                content.removeAttribute(key, range: NSRange(location: 0, length: content.length))
            }
            content.addAttributes(attrs, range: NSRange(location: 0, length: content.length))
            let prefix: String
            switch style {
            case .bullet: prefix = "• "
            case .numbered: prefix = "\(index + 1). "
            case .checklist: prefix = "☐\t"
            default: prefix = ""
            }
            content.insert(NSAttributedString(string: prefix, attributes: attrs), at: 0)
            if index < lines.count - 1 { content.append(NSAttributedString(string: "\n", attributes: attrs)) }
            replacement.append(content)
        }
        replace(range, with: replacement)
        refreshInlineAppearance()
        renumberLists()
        let end = range.location + replacement.length
        setSelectedRange(multiline ? NSRange(location: range.location, length: max(0, replacement.length - (replacement.string.hasSuffix("\n") ? 1 : 0)))
                         : NSRange(location: max(range.location, min(end - tail, string.utf16.count)), length: 0))
        typingAttributes = NoteDocument.attributes(for: style, color: ink, level: style.isList ? line(at: selectedRange().location).level : 0)
    }

    override func insertNewline(_ sender: Any?) {
        if currentStyle == .table {
            insertText("\u{2028}", replacementRange: selectedRange())
            return
        }
        let ns = string as NSString
        let range = ns.paragraphRange(for: NSRange(location: selectedRange().location, length: 0))
        let line = ns.substring(with: range).trimmingCharacters(in: .newlines)
        let style = currentStyle
        if style == .codeBlock, line.isEmpty || line == "\u{200B}",
           range.upperBound == currentCode?.range.upperBound || range.location == ns.length {
            replace(range, with: NSAttributedString(string: range.upperBound < ns.length ? "\n" : "",
                                                    attributes: NoteDocument.attributes(for: .body, color: ink)))
            typingAttributes = NoteDocument.attributes(for: .body, color: ink)
            return
        }
        let marker = NoteDocument.prefixMatch("^(• |[☐☑][ \\t]|[0-9]{1,9}[.)] )", in: line)
        if style.isList, line == marker, self.line(at: range.location).level > 0 {
            nestSelection(by: -1)
            return
        }
        if style != .codeBlock, let marker, line == marker {
            replace(range, with: NSAttributedString(string: range.upperBound < ns.length ? "\n" : "",
                attributes: NoteDocument.attributes(for: .body, color: ink)))
            typingAttributes = NoteDocument.attributes(for: .body, color: ink)
            return
        }
        if style == .quote && line.isEmpty {
            applyStyle(.body)
            super.insertNewline(sender)
            return
        }
        let nextStyle: NoteStyle = [.bullet, .numbered, .checklist, .quote, .codeBlock, .literal].contains(style) ? style : .body
        let prefix: String
        switch nextStyle {
        case .bullet: prefix = "• "
        case .checklist: prefix = "☐\t"
        case .numbered:
            let number = Int(line.prefix(while: { $0.isNumber })) ?? 0
            let separator = line.drop(while: { $0.isNumber }).first == ")" ? ")" : "."
            prefix = "\(number + 1)\(separator) "
        default: prefix = ""
        }
        var attrs = NoteDocument.attributes(for: nextStyle, color: ink, level: nextStyle.isList ? self.line(at: range.location).level : 0)
        if nextStyle.isList, range.location < ns.length, let indent = textStorage?.attribute(.noteIndent, at: range.location, effectiveRange: nil) { attrs[.noteIndent] = indent }
        if nextStyle == .codeBlock, let storage = textStorage, range.location < storage.length {
            let previous = storage.attributes(at: range.location, effectiveRange: nil)
            for key in [NSAttributedString.Key.noteCodeID, .noteCodeFence, .noteCodeClose, .noteCodeBodyLines] { attrs[key] = previous[key] }
        }
        replace(selectedRange(), with: NSAttributedString(string: "\n" + prefix, attributes: attrs))
        renumberLists()
        typingAttributes = attrs
    }

    override func deleteBackward(_ sender: Any?) {
        let ns = string as NSString
        let selection = selectedRange()
        let range = ns.paragraphRange(for: NSRange(location: selection.location, length: 0))
        let line = ns.substring(with: range)
        if selection.length == 0, [.bullet, .numbered, .checklist].contains(currentStyle),
           let marker = NoteDocument.prefixMatch("^(• |[☐☑][ \\t]|[0-9]{1,9}[.)] )", in: line),
           selection.location == range.location + marker.utf16.count {
            if self.line(at: range.location).level > 0 { nestSelection(by: -1); return }
            applyStyle(.body)
            setSelectedRange(NSRange(location: range.location, length: 0))
            return
        }
        super.deleteBackward(sender)
        renumberLists()
    }

    override func deleteForward(_ sender: Any?) {
        super.deleteForward(sender)
        renumberLists()
    }

    /// Structural edits keep a numbered run in sequence, retaining the first
    /// number and each line's delimiter. Opening a note never renumbers it.
    func renumberLists() {
        guard let storage = textStorage else { return }
        var offset = 0
        // The number that comes next, for each level of the list.
        var next: [Int?] = []
        let typing = typingAttributes
        while offset < storage.length {
            let ns = storage.string as NSString
            let lineRange = ns.lineRange(for: NSRange(location: offset, length: 0))
            let line = ns.substring(with: lineRange)
            let style = storage.attribute(.noteStyle, at: offset, effectiveRange: nil) as? String
            guard style == NoteStyle.numbered.rawValue,
                  let marker = NoteDocument.prefixMatch("^[0-9]{1,9}[.)] ", in: line),
                  let number = Int(marker.prefix(while: { $0.isNumber })) else {
                let isList = style.flatMap(NoteStyle.init)?.isList == true
                next = isList ? Array(next.prefix(storage.attribute(.noteLevel, at: offset, effectiveRange: nil) as? Int ?? 0)) : []
                offset = lineRange.upperBound
                continue
            }
            let level = storage.attribute(.noteLevel, at: offset, effectiveRange: nil) as? Int ?? 0
            next = Array(next.prefix(level + 1)) + Array(repeating: nil, count: max(0, level + 1 - next.count))
            let expected = next[level] ?? number
            let separator = marker.drop(while: { $0.isNumber }).first == ")" ? ")" : "."
            let updated = "\(expected)\(separator) "
            let delta = updated.utf16.count - marker.utf16.count
            if updated != marker {
                let selection = selectedRange()
                let attrs = storage.attributes(at: offset, effectiveRange: nil)
                let markerRange = NSRange(location: offset, length: marker.utf16.count)
                replace(markerRange, with: NSAttributedString(string: updated, attributes: attrs))
                let location = selection.location >= markerRange.upperBound
                    ? selection.location + delta : selection.location
                setSelectedRange(NSRange(location: max(0, min(location, storage.length)), length: 0))
            }
            next[level] = expected + 1
            offset = lineRange.upperBound + delta
        }
        typingAttributes = typing
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let manager = layoutManager as? NoteChecklistLayoutManager, let container = textContainer {
            let local = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
            if let index = manager.checklistIndex(at: local, in: container) {
                toggleChecklist(at: index)
                return
            }
        }
        super.mouseDown(with: event)
    }

    func toggleChecklistAtCaret() {
        toggleChecklist(at: selectedRange().location)
    }

    private func toggleChecklist(at location: Int) {
        guard let storage = textStorage, storage.length > 0 else { return }
        let ns = string as NSString
        let range = ns.paragraphRange(for: NSRange(location: location, length: 0))
        guard range.location < storage.length,
              storage.attribute(.noteStyle, at: range.location, effectiveRange: nil) as? String == NoteStyle.checklist.rawValue else { return }
        let char = ns.substring(with: NSRange(location: range.location, length: 1))
        guard char == "☐" || char == "☑" else { return }
        let selection = selectedRange()
        let attrs = storage.attributes(at: range.location, effectiveRange: nil)
        replace(NSRange(location: range.location, length: 1), with: NSAttributedString(
            string: char == "☐" ? "☑" : "☐", attributes: attrs))
        setSelectedRange(selection)
    }

    override func paste(_ sender: Any?) {
        if !paste(from: .general) { pasteAsPlainText(sender) }
        renumberLists()
    }

    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] { super.writablePasteboardTypes + (selectedMarkdown == nil ? [] : [.foglioMarkdown]) }
    override func writeSelection(to pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard type == .foglioMarkdown else { return super.writeSelection(to: pboard, type: type) }
        return selectedMarkdown.map { pboard.setString($0, forType: type) } ?? false
    }

    // MARK: Dropped files

    override var acceptableDragTypes: [NSPasteboard.PasteboardType] { super.acceptableDragTypes + [.fileURL] }
    private func dropsFiles(_ sender: any NSDraggingInfo) -> Bool { !Self.files(on: sender.draggingPasteboard).isEmpty }
    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { dropsFiles(sender) ? .copy : super.draggingEntered(sender) }
    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation { dropsFiles(sender) ? .copy : super.draggingUpdated(sender) }
    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let files = Self.files(on: sender.draggingPasteboard)
        guard !files.isEmpty else { return super.performDragOperation(sender) }
        window?.makeFirstResponder(self)
        setSelectedRange(NSRange(location: characterIndexForInsertion(at: convert(sender.draggingLocation, from: nil)), length: 0))
        guard ![.table, .codeBlock, .literal].contains(currentStyle) else {
            onEditorError?("Drop the file outside the table or code block.")
            return false
        }
        // The file goes below the line it is dropped on, so no sentence is split.
        let line = (string as NSString).paragraphRange(for: selectedRange())
        if line.length > 1 { setSelectedRange(NSRange(location: line.upperBound, length: 0)) }
        return attach(files)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event)
        guard currentLink != nil, let menu else { return menu }
        for (title, action) in [("Remove Link", #selector(removeCurrentLink)), ("Edit Link…", #selector(editCurrentLink))] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            menu.insertItem(item, at: 0)
        }
        return menu
    }
    @objc private func editCurrentLink() { onLinkRequest?() }
    @objc private func removeCurrentLink() { removeLink() }

    override func insertText(_ insertString: Any, replacementRange: NSRange) {
        let value = (insertString as? String) ?? (insertString as? NSAttributedString)?.string ?? ""
        if handleMarkdownPrefix(value) { return }
        // A pause starts a new step, so Undo does not remove a whole paragraph.
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastTyped > 1 { breakUndoCoalescing() }
        lastTyped = now
        super.insertText(insertString, replacementRange: replacementRange)
        didInsertEditorText(value)
    }

    /// macOS offers shortcuts to every view in the window, so an idle note must
    /// pass them on. Otherwise it takes ⌘K from search, and ⌘B changes its text.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if window?.firstResponder === self, handleEditorKey(event) { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        window?.makeFirstResponder(nil)
    }

    func replace(_ range: NSRange, with text: NSAttributedString) {
        // A command is its own step, separate from the typing around it.
        breakUndoCoalescing()
        guard shouldChangeText(in: range, replacementString: text.string) else { return }
        textStorage?.replaceCharacters(in: range, with: text)
        setSelectedRange(NSRange(location: range.location + text.length, length: 0))
        didChangeText()
    }
}

/// Leaves the scroll wheel to the page around it, for an editor that grows
/// with its text instead of scrolling.
private final class PageScrollingView: NSScrollView {
    override func scrollWheel(with event: NSEvent) { nextResponder?.scrollWheel(with: event) }

    override func tile() {
        super.tile()
        pinToTop()
    }

    /// A clip that starts shorter than its text leaves the text view above
    /// the top edge once it grows, so the start of the text would be hidden.
    func pinToTop() {
        if let document = documentView, document.frame.origin != .zero { document.setFrameOrigin(.zero) }
        if contentView.bounds.origin != .zero { contentView.scroll(to: .zero) }
    }
}
