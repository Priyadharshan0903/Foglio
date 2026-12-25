import AppKit

extension NSAttributedString.Key {
    /// How deeply a list item is nested. Absent at the top level.
    static let noteLevel = NSAttributedString.Key("FoglioNoteLevel")
    /// The item's own leading spaces, kept until its list is rearranged.
    static let noteIndent = NSAttributedString.Key("FoglioNoteIndent")
}

extension NoteStyle {
    var isList: Bool { [.bullet, .numbered, .checklist].contains(self) }
}

/// Nesting of the list items above the current line, from their leading spaces.
struct ListNesting {
    static let maximum = 5
    private var columns: [Int] = []

    /// The level of a list item, or nil when the line is not one.
    mutating func level(of line: String) -> Int? {
        var column = 0
        for character in line {
            if character == " " { column += 1 } else if character == "\t" { column += 4 - column % 4 } else { break }
        }
        let text = line.drop { $0 == " " || $0 == "\t" }
        guard NoteDocument.prefixMatch("^([-*+]|[0-9]{1,9}[.)]) ", in: String(text)) != nil else {
            // Blank and indented lines continue a list. Anything else ends it.
            if column == 0 && !text.isEmpty { columns = [] }
            return nil
        }
        // Without a list above, deep indentation is quoted text, not an item.
        if columns.isEmpty && column >= 4 { return nil }
        while let last = columns.last, column < last + 2 { columns.removeLast() }
        guard columns.count <= Self.maximum else { return nil }
        columns.append(column)
        return columns.count - 1
    }
}

extension NoteTextView {
    struct Line {
        let range: NSRange
        let style: NoteStyle
        let level: Int
    }

    func line(at location: Int) -> Line {
        let range = (string as NSString).paragraphRange(for: NSRange(location: min(location, string.utf16.count), length: 0))
        guard let storage = textStorage, range.location < storage.length else { return Line(range: range, style: .body, level: 0) }
        let attrs = storage.attributes(at: range.location, effectiveRange: nil)
        return Line(range: range, style: NoteStyle(rawValue: attrs[.noteStyle] as? String ?? "") ?? .body, level: attrs[.noteLevel] as? Int ?? 0)
    }

    override func insertTab(_ sender: Any?) {
        if currentStyle == .table { moveCell(forward: true) } else if line(at: selectedRange().location).style.isList { nestSelection(by: 1) } else { super.insertTab(sender) }
    }

    override func insertBacktab(_ sender: Any?) {
        if currentStyle == .table { moveCell(forward: false) } else if line(at: selectedRange().location).style.isList { nestSelection(by: -1) } else { super.insertBacktab(sender) }
    }

    /// Moves the selected items, and everything nested under them, one level.
    func nestSelection(by change: Int) {
        guard let storage = textStorage, storage.length > 0 else { return }
        let selection = selectedRange()
        let first = line(at: selection.location)
        guard first.style.isList else { return }
        // The whole list is rewritten, so that it uses one indentation.
        var start = first.range.location
        while start > 0, line(at: start - 1).style.isList { start = line(at: start - 1).range.location }
        var lines: [Line] = [], offset = start
        while offset < storage.length, line(at: offset).style.isList {
            lines.append(line(at: offset)); offset = lines.last!.range.upperBound
        }
        let last = selection.length > 0 ? selection.upperBound - 1 : selection.location
        guard let from = lines.firstIndex(where: { $0.range == first.range }) else { return }
        var to = from
        while to + 1 < lines.count, lines[to + 1].range.location <= last || lines[to + 1].level > first.level { to += 1 }
        let deepest = lines[from...to].map(\.level).max() ?? 0
        if change > 0 {
            guard from > 0, first.level <= lines[from - 1].level, deepest < ListNesting.maximum else { return }
        } else if first.level == 0 { return }

        let result = NSMutableAttributedString()
        for (index, item) in lines.enumerated() {
            let text = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: item.range))
            let level = max(0, item.level + (from...to ~= index ? change : 0)), all = NSRange(location: 0, length: text.length)
            text.removeAttribute(.noteIndent, range: all)
            NoteDocument.setLevel(level, on: text, style: item.style, color: ink)
            if index == from, change > 0, item.style == .numbered, let marker = NoteDocument.prefixMatch("^[0-9]{1,9}", in: text.string) {
                // A new nested list starts at 1. Otherwise numbering continues below.
                text.replaceCharacters(in: NSRange(location: 0, length: marker.utf16.count), with: "1")
            }
            result.append(text)
        }
        let range = NSRange(location: start, length: offset - start), delta = result.length - range.length
        replace(range, with: result)
        setSelectedRange(NSRange(location: max(start, selection.location + (selection.length == 0 ? delta : 0)), length: selection.length))
        renumberLists()
        var attrs = NoteDocument.attributes(for: first.style, color: ink, level: max(0, first.level + change))
        attrs[.notePrefix] = typingAttributes[.notePrefix]
        typingAttributes = attrs
    }

    /// Moves the selected lines past the line, table or code block beside them.
    func moveLines(up: Bool) {
        guard let storage = textStorage, storage.length > 0 else { return }
        let ns = string as NSString, selection = selectedRange()
        let moving = ns.paragraphRange(for: selection)
        guard up ? moving.location > 0 : moving.upperBound < ns.length || (moving.length > 0 && ns.character(at: moving.upperBound - 1) == 10) else { return }
        func block(_ location: Int) -> String? {
            guard location < storage.length else { return nil }
            let attrs = storage.attributes(at: location, effectiveRange: nil)
            return attrs[.noteTableID] as? String ?? attrs[.noteCodeID] as? String
        }
        let own = moving.length > 0 ? block(moving.location) : nil
        guard moving.length == 0 || block(moving.upperBound - 1) == own, own == nil || storage.attribute(.noteTableID, at: moving.location, effectiveRange: nil) == nil else { return }
        var other = ns.paragraphRange(for: NSRange(location: up ? moving.location - 1 : moving.upperBound, length: 0))
        let neighbour = other.length > 0 ? block(other.location) : nil
        // Lines stay inside their code block. Other lines go around a block.
        if own != nil { guard neighbour == own else { return } } else if let neighbour {
            var start = other.location, end = other.upperBound
            while start > 0, block(start - 1) == neighbour { start -= 1 }
            while end < storage.length, block(end) == neighbour { end += 1 }
            other = NSRange(location: start, length: end - start)
        }
        func piece(_ range: NSRange) -> NSMutableAttributedString {
            let text = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: range))
            if !text.string.hasSuffix("\n") {
                let attrs = text.length > 0 ? text.attributes(at: text.length - 1, effectiveRange: nil) : NoteDocument.attributes(for: .body, color: ink)
                text.append(NSAttributedString(string: "\n", attributes: attrs))
            }
            return text
        }
        let whole = NSUnionRange(moving, other), endsWithBreak = whole.length > 0 && ns.character(at: whole.upperBound - 1) == 10
        let mine = piece(moving), theirs = piece(other)
        // The list keeps its first number, so neighbours trade theirs.
        let number = "^[0-9]{1,9}", first = line(at: moving.location), second = line(at: other.location)
        if first.style == .numbered, second.style == .numbered, first.level == second.level,
           let a = NoteDocument.prefixMatch(number, in: mine.string), let b = NoteDocument.prefixMatch(number, in: theirs.string) {
            mine.replaceCharacters(in: NSRange(location: 0, length: a.utf16.count), with: b)
            theirs.replaceCharacters(in: NSRange(location: 0, length: b.utf16.count), with: a)
        }
        let result = NSMutableAttributedString(attributedString: up ? mine : theirs)
        result.append(up ? theirs : mine)
        if !endsWithBreak { result.deleteCharacters(in: NSRange(location: result.length - 1, length: 1)) }
        replace(whole, with: result)
        let start = whole.location + (up ? 0 : theirs.length)
        setSelectedRange(NSRange(location: min(start + selection.location - moving.location, string.utf16.count), length: selection.length))
        renumberLists()
        scrollRangeToVisible(selectedRange())
    }

    /// Removes bold, links and the rest from the selection, or the whole line.
    func clearFormatting() {
        guard let storage = textStorage, storage.length > 0, ![.codeBlock, .literal, .table].contains(currentStyle) else { return }
        let selection = selectedRange()
        let range = selection.length > 0 ? selection : (string as NSString).paragraphRange(for: selection)
        guard range.length > 0 else { return }
        let text = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: range))
        for key in InlineFormat.allCases.map(\.key) + [.noteLink, .link] {
            text.removeAttribute(key, range: NSRange(location: 0, length: text.length))
        }
        restyle(text)
        replace(range, with: text)
        setSelectedRange(selection)
        var typing = typingAttributes
        for key in InlineFormat.allCases.map(\.key) + [.noteLink, .link] { typing.removeValue(forKey: key) }
        typingAttributes = InlineMarkdown.appearance(typing)
    }
}
