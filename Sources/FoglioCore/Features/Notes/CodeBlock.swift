import AppKit

/// The opening delimiter and its language are attributes of the entire block.
/// Keep code literal, including tabs, punctuation and any trailing empty lines.
struct CodeBlock {
    let range: NSRange
    let fence: String
    let text: String

    static let languages = ["", "bash", "c", "cpp", "csharp", "css", "go", "html", "java", "javascript",
                            "json", "kotlin", "markdown", "python", "ruby", "rust", "sql", "swift", "typescript", "yaml"]
    static func label(_ language: String) -> String {
        ["": "Plain text", "cpp": "C++", "csharp": "C#", "css": "CSS", "html": "HTML", "javascript": "JavaScript",
         "json": "JSON", "sql": "SQL", "typescript": "TypeScript", "yaml": "YAML"][language] ?? language.capitalized
    }

    var delimiter: String { String(fence.prefix { $0 == fence.first }) }
    var language: String { String(fence.dropFirst(delimiter.count).split(whereSeparator: \.isWhitespace).first ?? "") }

    static func enclosing(_ selection: NSRange, in storage: NSAttributedString) -> CodeBlock? {
        guard storage.length > 0, selection.upperBound <= storage.length else { return nil }
        let index = min(selection.location, storage.length - 1)
        var range = NSRange()
        guard storage.attribute(.noteCodeID, at: index, longestEffectiveRange: &range,
                                in: NSRange(location: 0, length: storage.length)) != nil,
              selection.upperBound <= range.upperBound,
              let fence = storage.attribute(.noteCodeFence, at: index, effectiveRange: nil) as? String else { return nil }
        var body = (storage.string as NSString).substring(with: range)
        if body.hasSuffix("\n") { body.removeLast() }
        if body.hasSuffix("\u{200B}") { body.removeLast() }
        return CodeBlock(range: range, fence: fence, text: body)
    }
}

extension NoteTextView {
    var currentCode: CodeBlock? {
        guard currentStyle == .codeBlock, let storage = textStorage else { return nil }
        return CodeBlock.enclosing(selectedRange(), in: storage)
    }

    func insertCodeBlock() {
        guard currentStyle != .table, currentStyle != .codeBlock else { return }
        let selection = selectedRange()
        let ns = string as NSString
        var body = ns.substring(with: selection)
        var replaced = selection
        // Reuse the existing paragraph break as the separator after the fence.
        if body.hasSuffix("\n") {
            body.removeLast()
        } else if selection.upperBound < ns.length, ns.character(at: selection.upperBound) == 10 {
            replaced.length += 1
        }
        let prefix = selection.location > 0 && ns.character(at: selection.location - 1) != 10 ? "\n" : ""
        // A longer fence allows selected Markdown examples to contain triple backticks.
        let longest = body.components(separatedBy: "\n").map { $0.prefix { $0 == "\u{60}" }.count }.max() ?? 0
        let fence = String(repeating: "\u{60}", count: max(3, longest + 1))
        let block = NoteDocument.decode(prefix + fence + "\n" + body + "\n" + fence + "\n", color: ink)
        replace(replaced, with: block)
        let start = selection.location + prefix.utf16.count
        guard let storage = textStorage, start < storage.length else { return }
        setSelectedRange(NSRange(location: start, length: max(1, body.utf16.count)))
        typingAttributes = storage.attributes(at: start, effectiveRange: nil)
    }

    func setCodeLanguage(_ language: String) {
        guard let storage = textStorage, let block = currentCode,
              language.range(of: "^[A-Za-z0-9_+#.-]{0,40}$", options: .regularExpression) != nil,
              language != block.language else { return }
        let selection = selectedRange()
        let changed = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: block.range))
        let info = block.fence.dropFirst(block.delimiter.count).drop(while: \.isWhitespace)
        let suffix = info.dropFirst(block.language.count)
        changed.addAttribute(.noteCodeFence, value: block.delimiter + language + suffix,
                             range: NSRange(location: 0, length: changed.length))
        replace(block.range, with: changed)
        setSelectedRange(selection)
        typingAttributes = changed.attributes(at: 0, effectiveRange: nil)
        window?.makeFirstResponder(self)
    }

    func leaveCodeBlock() {
        guard let storage = textStorage, let block = currentCode else { return }
        let attrs = NoteDocument.attributes(for: .body, color: ink)
        var end = block.range.upperBound
        if (string as NSString).character(at: end - 1) != 10 {
            var separator = storage.attributes(at: end - 1, effectiveRange: nil)
            if separator[.noteCodeClose] == nil {
                separator[.noteCodeClose] = block.delimiter
                let closed = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: block.range))
                closed.addAttribute(.noteCodeClose, value: block.delimiter, range: NSRange(location: 0, length: closed.length))
                replace(block.range, with: closed)
            }
            replace(NSRange(location: end, length: 0), with: NSAttributedString(string: "\n", attributes: separator))
            end += 1
        }
        if end < storage.length && (storage.string as NSString).character(at: end) != 10 {
            replace(NSRange(location: end, length: 0), with: NSAttributedString(string: "\n", attributes: attrs))
        }
        setSelectedRange(NSRange(location: end, length: 0))
        typingAttributes = attrs
        window?.makeFirstResponder(self)
    }
}
