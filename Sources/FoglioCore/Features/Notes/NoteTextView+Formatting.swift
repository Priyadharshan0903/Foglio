import AppKit

enum EditorCommand: String, CaseIterable {
    case body, heading1, heading2, heading3, heading4, bullet, numbered, checklist, quote
    case codeBlock, divider, table, link, date, attachment, emoji, copyMarkdown, clearFormatting
    var label: String {
        switch self {
        case .body: "Body text"
        case .heading1: "Heading 1"
        case .heading2: "Heading 2"
        case .heading3: "Heading 3"
        case .heading4: "Heading 4"
        case .bullet: "Bulleted list"
        case .numbered: "Numbered list"
        case .checklist: "Checklist"
        case .quote: "Quote"
        case .codeBlock: "Code block"
        case .divider: "Divider"
        case .table: "Table"
        case .link: "Link"
        case .date: "Date"
        case .attachment: "File or image"
        case .emoji: "Emoji"
        case .copyMarkdown: "Copy as Markdown"
        case .clearFormatting: "Clear formatting"
        }
    }
}

extension NoteTextView {
    var currentFormats: Set<InlineFormat> {
        let attrs: [NSAttributedString.Key: Any]
        if selectedRange().length > 0, let storage = textStorage {
            attrs = storage.attributes(at: selectedRange().location, effectiveRange: nil)
        } else { attrs = typingAttributes }
        return Set(InlineFormat.allCases.filter { attrs[$0.key] != nil })
    }

    func toggleInline(_ format: InlineFormat) {
        guard ![.codeBlock, .literal].contains(currentStyle) else { return }
        window?.makeFirstResponder(self)
        let selection = selectedRange()
        let remove = currentFormats.contains(format)
        let delimiter: String
        switch format {
        case .bold: delimiter = "**"
        case .italic: delimiter = "_"
        case .underline: delimiter = "<u>"
        case .strike: delimiter = "~~"
        case .code: delimiter = "\u{0060}"
        case .highlight: delimiter = "=="
        }
        if selection.length == 0 {
            var attrs = typingAttributes
            if remove { attrs.removeValue(forKey: format.key) } else { attrs[format.key] = delimiter }
            typingAttributes = InlineMarkdown.appearance(attrs)
            return
        }
        guard let storage = textStorage else { return }
        let replacement = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: selection))
        if remove { replacement.removeAttribute(format.key, range: NSRange(location: 0, length: replacement.length)) }
        else { replacement.addAttribute(format.key, value: delimiter, range: NSRange(location: 0, length: replacement.length)) }
        var codeRanges = [NSRange]()
        replacement.enumerateAttribute(.noteStyle, in: NSRange(location: 0, length: replacement.length)) { value, range, _ in
            if value as? String == NoteStyle.codeBlock.rawValue || value as? String == NoteStyle.literal.rawValue { codeRanges.append(range) }
        }
        for range in codeRanges { replacement.removeAttribute(format.key, range: range) }
        for (index, character) in replacement.string.utf16.enumerated() where character == 10 {
            replacement.removeAttribute(format.key, range: NSRange(location: index, length: 1))
        }
        restyle(replacement)
        replace(selection, with: replacement)
        setSelectedRange(selection)
    }

    func refreshInlineAppearance() {
        guard let storage = textStorage else { return }
        restyle(storage)
    }

    /// Applies a new line spacing or text size. Table cells keep their borders.
    func refreshParagraphs() {
        guard let storage = textStorage else { return }
        var runs: [(NSRange, NSParagraphStyle)] = []
        storage.enumerateAttributes(in: NSRange(location: 0, length: storage.length)) { attrs, range, _ in
            guard let old = attrs[.paragraphStyle] as? NSParagraphStyle else { return }
            let style = NoteStyle(rawValue: attrs[.noteStyle] as? String ?? "") ?? .body
            let fresh = NoteDocument.attributes(for: style, color: ink, level: attrs[.noteLevel] as? Int ?? 0)[.paragraphStyle] as! NSParagraphStyle
            guard !old.textBlocks.isEmpty else { return runs.append((range, fresh)) }
            let cell = old.mutableCopy() as! NSMutableParagraphStyle
            cell.lineSpacing = fresh.lineSpacing
            runs.append((range, cell))
        }
        for (range, style) in runs { storage.addAttribute(.paragraphStyle, value: style, range: range) }
    }

    func restyle(_ text: NSMutableAttributedString) {
        var runs: [(NSRange, [NSAttributedString.Key: Any])] = []
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attrs, range, _ in
            runs.append((range, InlineMarkdown.appearance(attrs)))
        }
        for (range, attrs) in runs { text.setAttributes(attrs, range: range) }
    }

    func insertLink(label: String, target: String) {
        guard InlineMarkdown.safeURL(target) != nil || InlineMarkdown.attachmentURL(target, baseURL: attachmentBaseURL) != nil else { return }
        let selection = selectedRange()
        var attrs = NoteDocument.attributes(for: currentStyle, color: ink)
        attrs[.noteLink] = target
        attrs[.link] = InlineMarkdown.safeURL(target) ?? InlineMarkdown.attachmentURL(target, baseURL: attachmentBaseURL)
        let text = label.isEmpty ? target : label
        replace(selection, with: NSAttributedString(string: text, attributes: InlineMarkdown.appearance(attrs)))
        typingAttributes = NoteDocument.attributes(for: currentStyle, color: ink)
        window?.makeFirstResponder(self)
    }

    func removeLink() {
        // Without a selection, the link around the caret is removed.
        let caret = selectedRange(), selection = caret.length > 0 ? caret : currentLink?.range ?? caret
        guard let storage = textStorage, selection.length > 0 else { return }
        let copy = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: selection))
        for key in [NSAttributedString.Key.noteLink, .link] { copy.removeAttribute(key, range: NSRange(location: 0, length: copy.length)) }
        restyle(copy)
        replace(selection, with: copy)
        setSelectedRange(caret)
    }

    func execute(_ command: EditorCommand) {
        window?.makeFirstResponder(self)
        switch command {
        case .body: applyStyle(.body)
        case .heading1: applyStyle(.title)
        case .heading2: applyStyle(.heading)
        case .heading3: applyStyle(.heading3)
        case .heading4: applyStyle(.heading4)
        case .bullet: applyStyle(.bullet)
        case .numbered: applyStyle(.numbered)
        case .checklist: applyStyle(.checklist)
        case .quote: applyStyle(.quote)
        case .codeBlock: insertCodeBlock()
        case .divider: insertBlock("---")
        case .table: insertBlock("| Column 1 | Column 2 |\n| --- | --- |\n| Value | Value |")
        case .link: onLinkRequest?()
        case .date:
            let formatter = DateFormatter()
            formatter.dateStyle = .medium
            insertText(formatter.string(from: Date()), replacementRange: selectedRange())
        case .emoji: NSApp.orderFrontCharacterPalette(nil)
        case .attachment: chooseAttachments()
        case .clearFormatting: clearFormatting()
        case .copyMarkdown:
            guard let storage = textStorage else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(NoteDocument.encode(storage), forType: .string)
        }
    }

    func insertMarkdown(_ markdown: String) {
        replace(selectedRange(), with: NoteDocument.decode(markdown, color: ink, baseURL: attachmentBaseURL))
        typingAttributes = NoteDocument.attributes(for: currentStyle, color: ink)
    }

    func insertBlock(_ markdown: String) {
        let ns = string as NSString
        let selection = selectedRange()
        let paragraph = ns.paragraphRange(for: selection)
        let before = ns.substring(with: NSRange(location: paragraph.location, length: selection.location - paragraph.location))
        let prefix = before.isEmpty || before.hasSuffix("\n") ? "" : "\n"
        insertMarkdown(prefix + markdown + "\n")
        typingAttributes = NoteDocument.attributes(for: .body, color: ink)
    }

    private func chooseAttachments() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.message = "Add files or images to this document."
        let completion: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK, let self else { return }
            attach(panel.urls)
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: completion) }
        else { panel.begin(completionHandler: completion) }
    }

    func handleEditorKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if flags.isSuperset(of: [.command, .control]), !flags.contains(.option), !flags.contains(.shift) {
            switch event.specialKey {
            case .upArrow?: moveLines(up: true)
            case .downArrow?: moveLines(up: false)
            default: return false
            }
            return true
        }
        if flags.isSuperset(of: [.command, .option]), !flags.contains(.control), !flags.contains(.shift) {
            let styles: [String: NoteStyle] = ["0": .body, "1": .title, "2": .heading, "3": .heading3, "4": .heading4]
            guard let style = styles[key], ![.codeBlock, .literal].contains(currentStyle) else { return false }
            applyStyle(style)
            return true
        }
        guard flags.contains(.command), !flags.contains(.option), !flags.contains(.control) else { return false }
        if flags.contains(.shift) {
            switch key {
            case "s": toggleInline(.strike)
            case "h": toggleInline(.highlight)
            case "7", "&": applyStyle(.checklist)
            case "8", "*": applyStyle(.bullet)
            case "9", "(": applyStyle(.numbered)
            case "\\", "|": execute(.codeBlock)
            case "u": execute(.attachment)
            default: return false
            }
        } else {
            switch key {
            case "b": toggleInline(.bold)
            case "i": toggleInline(.italic)
            case "u": toggleInline(.underline)
            case "e": toggleInline(.code)
            case "\\": clearFormatting()
            case "k": if ![.codeBlock, .literal].contains(currentStyle) { onLinkRequest?() }
            case "\r": guard currentStyle == .checklist else { return false }; toggleChecklistAtCaret()
            default: return false
            }
        }
        return true
    }

    /// Markdown shortcuts apply only to a complete prefix at the caret.
    func handleMarkdownPrefix(_ text: String) -> Bool {
        guard text == " ", selectedRange().length == 0, ![.codeBlock, .literal].contains(currentStyle) else { return false }
        let ns = string as NSString
        let selection = selectedRange()
        let range = ns.paragraphRange(for: NSRange(location: selection.location, length: 0))
        let prefix = ns.substring(with: NSRange(location: range.location, length: selection.location - range.location))
        let style: NoteStyle
        switch prefix {
        case "#": style = .title
        case "##": style = .heading
        case "###": style = .heading3
        case "####": style = .heading4
        case "-", "*", "+": style = .bullet
        case "1.", "1)": style = .numbered
        case "[]", "[ ]", "- [ ]", "• []", "• [ ]": style = .checklist
        case ">": style = .quote
        case "---", "___":
            replace(NSRange(location: range.location, length: prefix.utf16.count), with: NSAttributedString(string: "", attributes: NoteDocument.attributes(for: .body, color: ink)))
            execute(.divider)
            return true
        case "\u{0060}\u{0060}\u{0060}":
            replace(NSRange(location: range.location, length: prefix.utf16.count), with: NSAttributedString(string: "", attributes: NoteDocument.attributes(for: .body, color: ink)))
            execute(.codeBlock)
            return true
        default: return false
        }
        replace(NSRange(location: range.location, length: prefix.utf16.count), with: NSAttributedString(string: "", attributes: NoteDocument.attributes(for: .body, color: ink)))
        applyStyle(style)
        return true
    }

    func didInsertEditorText(_ text: String) {
        let selection = selectedRange()
        let ns = string as NSString
        let range = ns.paragraphRange(for: NSRange(location: selection.location, length: 0))
        if text == "/", selection.location == range.location + 1, ![.literal, .codeBlock, .table].contains(currentStyle) {
            pendingSlash = NSRange(location: range.location, length: 1)
            DispatchQueue.main.async { [weak self] in self?.showSlashMenu() }
        }
        guard ["*", "_", "~", "=", "\u{0060}", ")", ">"].contains(text), ![.literal, .codeBlock].contains(currentStyle),
              selection.location == range.upperBound || (selection.location == range.upperBound - 1 && ns.substring(with: NSRange(location: range.upperBound - 1, length: 1)) == "\n"),
              let storage = textStorage else { return }
        let length = ns.substring(with: range).trimmingCharacters(in: .newlines).utf16.count
        let lineRange = NSRange(location: range.location, length: length)
        let existing = storage.attributedSubstring(from: lineRange)
        var source = ""
        existing.enumerateAttributes(in: NSRange(location: 0, length: existing.length)) { attrs, run, _ in
            let rich = existing.attributedSubstring(from: run)
            if InlineFormat.allCases.contains(where: { attrs[$0.key] != nil }) || attrs[.noteLink] != nil {
                source += InlineMarkdown.encode(rich)
            } else { source += rich.string }
        }
        let replacement = InlineMarkdown.decode(source, attributes: NoteDocument.attributes(for: currentStyle, color: ink), baseURL: attachmentBaseURL)
        if replacement.string != existing.string {
            replace(lineRange, with: replacement)
            setSelectedRange(NSRange(location: range.location + replacement.length, length: 0))
            typingAttributes = NoteDocument.attributes(for: currentStyle, color: ink)
        }
    }

    private func showSlashMenu() {
        guard let pendingSlash, (string as NSString).length > pendingSlash.location,
              (string as NSString).substring(with: pendingSlash) == "/" else { return }
        guard let window else { return }
        let rect = firstRect(forCharacterRange: selectedRange(), actualRange: nil)
        let point = convert(window.convertPoint(fromScreen: NSPoint(x: rect.minX, y: rect.minY)), from: nil)
        onSlashRequest?(CGPoint(x: point.x - visibleRect.minX, y: point.y - visibleRect.minY))
    }

    func chooseSlashCommand(_ command: EditorCommand) {
        defer { pendingSlash = nil }
        guard let pendingSlash, pendingSlash.upperBound <= string.utf16.count,
              (string as NSString).substring(with: pendingSlash) == "/" else { return }
        replace(pendingSlash, with: NSAttributedString(string: "", attributes: NoteDocument.attributes(for: .body, color: ink)))
        execute(command)
    }
}
