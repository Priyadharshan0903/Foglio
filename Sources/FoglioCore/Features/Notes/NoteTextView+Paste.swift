import AppKit

extension NSPasteboard.PasteboardType {
    static let foglioMarkdown = NSPasteboard.PasteboardType("app.foglio.markdown")
}

extension NoteTextView {
    private static let imageTypes: Set = ["png", "jpg", "jpeg", "gif", "heic", "tiff", "webp"]

    /// Picks the richest form of the clipboard that the editor can keep.
    func paste(from pasteboard: NSPasteboard) -> Bool {
        guard ![.codeBlock, .literal].contains(currentStyle) else { return false }
        let files = Self.files(on: pasteboard)
        if !files.isEmpty { return attach(files) }
        if let markdown = pasteboard.string(forType: .foglioMarkdown) { insertPasted(markdown); return true }
        let text = pasteboard.string(forType: .string)
        if let text, selectedRange().length > 0, !(string as NSString).substring(with: selectedRange()).contains("\n") {
            let target = text.trimmingCharacters(in: .whitespacesAndNewlines)
            // Pasting an address over words links them.
            if !target.contains(where: \.isWhitespace), InlineMarkdown.safeURL(target) != nil {
                let selection = selectedRange()
                insertLink(label: (string as NSString).substring(with: selection), target: target)
                return true
            }
        }
        let html = currentStyle == .table ? nil : pasteboard.string(forType: .html).flatMap { $0.utf8.count < 2_000_000 ? $0 : nil }
        if let html, Self.isDocument(html), let markdown = HTMLMarkdown.convert(html) { insertPasted(markdown); return true }
        if let text, text.range(of: #"(?m)^(#{1,6} |[ \t]*[-*+] |[ \t]*[0-9]+[.)] |> |\x60{3}|\|)|\*\*.+\*\*|\[[^\]]+\]\("#, options: .regularExpression) != nil {
            insertPasted(text)
            return true
        }
        if let html, let markdown = HTMLMarkdown.convert(html) { insertPasted(markdown); return true }
        if text == nil, let image = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff).flatMap({ NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) }) {
            return attach(image)
        }
        return false
    }

    /// Whether the HTML is formatted text rather than source code. Code editors
    /// and code blocks copy only colored spans, sometimes inside `pre`, and
    /// Markdown source copied from them should stay Markdown.
    private static func isDocument(_ html: String) -> Bool {
        html.range(of: #"(?i)<(h[1-6]|p|a|b|strong|em|i|ul|ol|table|blockquote)\b"#, options: .regularExpression) != nil
    }

    /// A few words join the paragraph they land in. Whole paragraphs keep their own style.
    private func insertPasted(_ markdown: String) {
        let rich = NoteDocument.decode(markdown, color: ink, baseURL: attachmentBaseURL)
        let plain = rich.length > 0 && rich.attribute(.noteStyle, at: 0, effectiveRange: nil) as? String == NoteStyle.body.rawValue
        guard plain, !rich.string.contains("\n"), !markdown.contains("\n") else { return insertMarkdown(markdown) }
        var attributes = typingAttributes
        for key in attributes.keys where key.rawValue.hasPrefix("FoglioInline") || key == .noteLink || key == .link { attributes[key] = nil }
        replace(selectedRange(), with: InlineMarkdown.decode(markdown, attributes: attributes, baseURL: attachmentBaseURL))
    }

    /// The selection as Markdown, so formatting survives a move between notes.
    var selectedMarkdown: String? {
        guard let storage = textStorage, selectedRange().length > 0 else { return nil }
        let copy = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: selectedRange()))
        let all = NSRange(location: 0, length: copy.length)
        var supported = true
        copy.enumerateAttribute(.noteStyle, in: all) { value, _, _ in
            if [NoteStyle.table, .codeBlock, .literal].contains(NoteStyle(rawValue: value as? String ?? "") ?? .body) { supported = false }
        }
        guard supported else { return nil }
        // Part of a line is copied as words, without its heading or list marker.
        let line = (string as NSString).paragraphRange(for: selectedRange())
        if !copy.string.contains("\n"), selectedRange().length < line.length - (string as NSString).substring(with: line).suffix(1).filter({ $0 == "\n" }).count {
            for key in [NSAttributedString.Key.notePrefix, .noteLevel, .noteIndent] { copy.removeAttribute(key, range: all) }
            copy.addAttribute(.noteStyle, value: NoteStyle.body.rawValue, range: all)
        }
        return NoteDocument.encode(copy)
    }

    /// The note being edited in a window, also while its find bar has the focus.
    static func editing(in window: NSWindow?) -> NoteTextView? {
        var view = window?.firstResponder as? NSView
        while let current = view {
            if let editor = current as? NoteTextView ?? (current as? NSScrollView)?.documentView as? NoteTextView { return editor }
            view = current.superview
        }
        return nil
    }

    func showFind() {
        let item = NSMenuItem()
        item.tag = NSTextFinder.Action.showFindInterface.rawValue
        performTextFinderAction(item)
    }

    static func files(on pasteboard: NSPasteboard) -> [URL] {
        (pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []).filter { !$0.hasDirectoryPath }
    }

    /// Copies files into the library and places them at the caret.
    @discardableResult
    func attach(_ files: [URL]) -> Bool {
        guard let root = attachmentBaseURL else {
            onEditorError?("Open a saved document before attaching a file.")
            return true
        }
        do {
            insertBlock(try files.map { source -> String in
                let path = try LibraryAttachments.copy(source, into: root)
                let label = source.lastPathComponent.replacingOccurrences(of: "]", with: "").replacingOccurrences(of: "[", with: "")
                return (Self.imageTypes.contains(source.pathExtension.lowercased()) ? "!" : "") + "[\(label)](\(path))"
            }.joined(separator: "\n"))
        } catch { onEditorError?(error.localizedDescription) }
        return true
    }

    private func attach(_ image: Data) -> Bool {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true).appendingPathComponent("Pasted image.png")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try image.write(to: file)
        } catch { onEditorError?(error.localizedDescription); return true }
        return attach([file])
    }

    // MARK: - Links

    struct Link { let range: NSRange, label: String, target: String }

    /// The link the caret is in or next to, or that the selection starts in.
    var currentLink: Link? {
        guard let storage = textStorage, storage.length > 0 else { return nil }
        let caret = selectedRange().location, all = NSRange(location: 0, length: storage.length)
        for index in [caret, caret - 1] where index >= 0 && index < storage.length {
            var range = NSRange()
            if let target = storage.attribute(.noteLink, at: index, longestEffectiveRange: &range, in: all) as? String {
                return Link(range: range, label: (storage.string as NSString).substring(with: range), target: target)
            }
        }
        return nil
    }

    // MARK: - Tables

    /// Moves to the next or previous cell. Past the last one, a row is added.
    func moveCell(forward: Bool) {
        guard let storage = textStorage, let here = cell(at: selectedRange().location) else { return }
        let next = forward ? here.range.upperBound : here.range.location - 1
        if next >= 0, next < storage.length, let target = cell(at: next), target.table == here.table {
            select(target.range)
        } else if forward {
            let row = here.row
            editTable(.addRow)
            var index = selectedRange().location
            while index < storage.length, let target = cell(at: index) {
                if target.row > row { return select(target.range) }
                index = target.range.upperBound
            }
        }
    }

    private func cell(at location: Int) -> (table: String, row: Int, range: NSRange)? {
        guard let storage = textStorage, storage.length > 0 else { return nil }
        let index = min(location, storage.length - 1)
        guard let table = storage.attribute(.noteTableID, at: index, effectiveRange: nil) as? String,
              let row = storage.attribute(.noteTableRow, at: index, effectiveRange: nil) as? Int else { return nil }
        return (table, row, (storage.string as NSString).paragraphRange(for: NSRange(location: index, length: 0)))
    }

    private func select(_ range: NSRange) {
        let text = (string as NSString).substring(with: range), length = text.utf16.count - (text.hasSuffix("\n") ? 1 : 0)
        // An empty cell holds an invisible character, which is not selected.
        setSelectedRange(text.hasPrefix("\u{200B}") ? NSRange(location: range.location + 1, length: max(0, length - 1)) : NSRange(location: range.location, length: length))
        scrollRangeToVisible(selectedRange())
    }
}
