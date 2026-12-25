import AppKit
@testable import FoglioCore

/// Undo has to return to exactly the earlier text, whatever was edited.
@MainActor
func editorUndoTests() {
    func editor(_ body: String) -> NoteTextView {
        let view = NoteTextView(frame: NSRect(x: 0, y: 0, width: 560, height: 480))
        view.isRichText = true; view.allowsUndo = true
        view.textStorage?.setAttributedString(NoteDocument.decode(body, color: .labelColor))
        view.typingAttributes = NoteDocument.attributes(for: .body, color: .labelColor)
        view.undoManager?.groupsByEvent = false
        return view
    }
    func markdown(_ view: NoteTextView) -> String { NoteDocument.encode(view.textStorage!) }
    func step(_ view: NoteTextView, _ edit: () -> Void) {
        view.undoManager?.beginUndoGrouping(); edit(); view.breakUndoCoalescing(); view.undoManager?.endUndoGrouping()
    }
    func type(_ view: NoteTextView, _ text: String) {
        for character in text { view.insertText(String(character), replacementRange: NSRange(location: NSNotFound, length: 0)) }
    }

    Check.suite("Editor undo — the menu commands reach the note") {
        let view = editor("Plan")
        let undo = NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        Check.expect(!view.validateUserInterfaceItem(undo) && !view.validateUserInterfaceItem(redo), "an untouched note has nothing to undo")
        view.setSelectedRange(NSRange(location: 4, length: 0))
        step(view) { type(view, " B") }
        Check.expect(view.validateUserInterfaceItem(undo), "typing enables Undo")
        Check.expect(view.tryToPerform(undo.action!, with: undo), "the text view handles Undo itself")
        Check.equal(markdown(view), "Plan", "Undo removes the typed text")
        Check.expect(view.validateUserInterfaceItem(redo), "Undo enables Redo")
        view.tryToPerform(redo.action!, with: redo)
        Check.equal(markdown(view), "Plan B", "Redo types it again")
    }
    Check.suite("Editor undo — the caret stays with the text") {
        for (prefix, expected) in [("-", "- Buy paper"), ("##", "## Buy paper"), ("1.", "1. Buy paper"), ("[]", "- [ ] Buy paper")] {
            let view = editor("Buy paper")
            view.setSelectedRange(NSRange(location: 0, length: 0))
            step(view) { type(view, prefix + " ") }
            Check.equal(markdown(view), expected, "\(prefix) starts a style in front of existing text")
            step(view) { type(view, "X") }
            Check.equal(markdown(view), expected.replacingOccurrences(of: "Buy", with: "XBuy"), "typing continues at the start, not the end")
        }
        let view = editor("One\nTwo\nThree")
        view.setSelectedRange(NSRange(location: 1, length: 5))
        step(view) { view.applyStyle(.bullet); view.applyStyle(.numbered) }
        Check.equal(markdown(view), "1. One\n2. Two\nThree", "a second style applies to the same paragraphs")
    }
    Check.suite("Editor lists — nesting") {
        for body in ["- One\n  - Two\n    - Three\n- Four", "1. One\n   1. Two\n   2. Three\n2. Four", "- [ ] One\n\t- [x] Two\n\t\t- Three",
                     "- One\n\n    - Two after a blank line", "Text\n    - quoted, not a list", "- One\n  continued\n  - Two"] {
            Check.equal(markdown(editor(body)), body, "a nested list opens and saves unchanged")
        }
        let view = editor("- One\n- Two\n- Three")
        view.setSelectedRange(NSRange(location: 8, length: 0))
        step(view) { view.insertTab(nil) }
        Check.equal(markdown(view), "- One\n    - Two\n- Three", "Tab nests an item under the one above")
        Check.equal(view.selectedRange().location, 8, "the caret stays in the item")
        step(view) { view.insertTab(nil) }
        Check.equal(markdown(view), "- One\n    - Two\n- Three", "an item cannot skip a level")
        view.setSelectedRange(NSRange(location: 11, length: 0))
        step(view) { view.insertNewline(nil); type(view, "New") }
        Check.equal(markdown(view), "- One\n    - Two\n    - New\n- Three", "Return continues at the same level")
        step(view) { view.insertNewline(nil); view.insertNewline(nil) }
        Check.equal(markdown(view), "- One\n    - Two\n    - New\n- \n- Three", "Return on an empty nested item moves it out")
        while view.undoManager!.canUndo { view.undo(nil) }
        Check.equal(markdown(view), "- One\n- Two\n- Three", "nesting can be undone")

        let family = editor("- A\n    - B\n        - C\n- D")
        family.setSelectedRange(NSRange(location: family.string.utf16.count, length: 0))
        step(family) { family.insertTab(nil) }
        family.setSelectedRange(NSRange(location: 6, length: 0))
        step(family) { family.insertBacktab(nil) }
        Check.equal(markdown(family), "- A\n- B\n    - C\n    - D", "items nested under a moved item go with it")

        let numbers = editor("1. One\n2. Two\n3. Three")
        numbers.setSelectedRange(NSRange(location: 9, length: 0))
        step(numbers) { numbers.insertTab(nil) }
        Check.equal(markdown(numbers), "1. One\n    1. Two\n2. Three", "a nested numbered list starts at 1 and the outer one continues")
        step(numbers) { numbers.insertBacktab(nil) }
        Check.equal(markdown(numbers), "1. One\n2. Two\n3. Three", "Shift-Tab restores the numbering")
        let imported = editor("- One\n  - Two\n  - Three")
        imported.setSelectedRange(NSRange(location: imported.string.utf16.count, length: 0))
        step(imported) { imported.insertNewline(nil); type(imported, "Four") }
        Check.equal(markdown(imported), "- One\n  - Two\n  - Three\n  - Four", "new items follow the indentation already in the file")
    }
    Check.suite("Editor lines — move, highlight and clear") {
        let view = editor("One\n- Two\n# Three")
        view.setSelectedRange(NSRange(location: view.string.utf16.count, length: 0))
        step(view) { view.moveLines(up: true) }
        Check.equal(markdown(view), "One\n# Three\n- Two", "a line moves up with its style")
        step(view) { view.moveLines(up: true); view.moveLines(up: true) }
        Check.equal(markdown(view), "# Three\nOne\n- Two", "the first line stays first")
        Check.equal(view.selectedRange().location, 5, "the caret moves with the line")
        let table = editor("Top\n| A | B |\n| --- | --- |\n| 1 | 2 |\nEnd")
        table.setSelectedRange(NSRange(location: 0, length: 0))
        step(table) { table.moveLines(up: false) }
        Check.equal(markdown(table), "| A | B |\n| --- | --- |\n| 1 | 2 |\nTop\nEnd", "a line moves around a table, not into it")
        let numbered = editor("1. One\n2. Two")
        numbered.setSelectedRange(NSRange(location: 0, length: 0))
        step(numbered) { numbered.moveLines(up: false) }
        Check.equal(markdown(numbered), "1. Two\n2. One", "moved items are renumbered")

        for body in ["Some ==marked== text", "a == b and c == d", "x==y", "if x==1 or y==2", "a === b", "un<mark>believ</mark>able"] { Check.equal(markdown(editor(body)), body, "highlights and comparisons are kept") }
        Check.expect(editor("a == b and c == d").string.contains("=="), "a comparison is not a highlight")
        Check.equal(editor("if x==1 or y==2").string, "if x==1 or y==2", "comparisons without spaces stay visible")
        Check.equal(editor("(==marked==), \"==too==\"").string, "(marked), \"too\"", "a highlight can follow punctuation")
        for typed in ["a===b", "x==1 or y==2", "=====", "a == b"] {
            let source = editor("Line"); source.setSelectedRange(NSRange(location: 4, length: 0))
            step(source) { type(source, " " + typed) }
            Check.equal(editor(markdown(source)).string, "Line " + typed, "typed “\(typed)” reads back unchanged")
        }
        let word = editor("unbelievable")
        word.setSelectedRange(NSRange(location: 2, length: 6))
        step(word) { word.toggleInline(.highlight) }
        Check.equal(markdown(word), "un<mark>believ</mark>able", "a highlight inside a word is kept")
        Check.expect(editor(markdown(word)).textStorage!.attribute(.backgroundColor, at: 3, effectiveRange: nil) != nil, "and is still there after reopening")
        let lines = editor("One ==two==\nThree")
        Check.expect(lines.textStorage!.attribute(.backgroundColor, at: 7, effectiveRange: nil) == nil, "a highlight stops at its last letter")
        lines.setSelectedRange(NSRange(location: 0, length: lines.string.utf16.count))
        step(lines) { lines.toggleInline(.highlight) }
        Check.equal(markdown(lines), "==One two==\n==Three==", "a highlight over several lines closes on each line")
        let marked = editor("Plain")
        marked.setSelectedRange(NSRange(location: 0, length: 5))
        step(marked) { marked.toggleInline(.highlight); marked.toggleInline(.bold) }
        Check.equal(markdown(marked), "**==Plain==**", "highlight combines with bold")
        step(marked) { marked.clearFormatting() }
        Check.equal(markdown(marked), "Plain", "clear formatting leaves the text")
    }
    let board = NSPasteboard(name: NSPasteboard.Name("foglio-tests-\(UUID())"))
    defer { board.releaseGlobally() }
    func put(_ values: [NSPasteboard.PasteboardType: String]) {
        board.clearContents()
        for (type, value) in values { board.setString(value, forType: type) }
    }
    Check.suite("Editor paste — web content") {
        func html(_ source: String) -> String? { HTMLMarkdown.convert(source) }
        Check.equal(html("<h2>Plan</h2><p>Some <b>bold</b>, <i>italic</i> and <a href='https://example.com/a'>a link</a>.</p>"),
                    "## Plan\n\nSome **bold**, _italic_ and [a link](https://example.com/a).", "headings, emphasis and links")
        Check.equal(html("<ul><li>One<ul><li>Two</li></ul></li><li>Three</li></ul><ol><li>A</li><li>B</li></ol>"),
                    "- One\n    - Two\n- Three\n\n1. A\n2. B", "nested and numbered lists")
        Check.equal(html("<p>First</p><ol start='3'><li>C</li><li>D</li></ol>"), "First\n\n3. C\n4. D", "a continued list keeps its numbers")
        Check.equal(html("<p>un<mark>believ</mark>able</p>"), "un<mark>believ</mark>able", "highlights are kept inside words")
        Check.equal(html("<table><tr><th>A</th><th>B</th></tr><tr><td>1</td><td>x|y</td></tr></table>"),
                    "| A | B |\n| --- | --- |\n| 1 | x\\|y |", "tables")
        Check.equal(html("<pre><code>let a = 1\nlet b = 2</code></pre><blockquote>Said</blockquote>"), "```\nlet a = 1\nlet b = 2\n```\n\n> Said", "code and quotes")
        Check.equal(html("<b style='font-weight:normal'><p>Docs <span style='font-weight:700'>strong</span></p></b>"), "Docs **strong**", "Google Docs wraps the page in a normal-weight b")
        Check.expect(html("<p>Only words</p>") == nil, "unformatted text is pasted as text")
        let unsafe = html("<p><b>Hi</b><script>alert(1)</script> <a href='javascript:alert(1)'>go</a><img src='https://example.com/x.png'></p>") ?? ""
        Check.expect(unsafe.contains("**Hi**") && !unsafe.contains("alert") && !unsafe.contains("example.com"), "scripts, unsafe links and remote images are left out")
    }
    Check.suite("Editor paste — into a note") {
        let list = editor("- Buy ")
        list.setSelectedRange(NSRange(location: list.string.utf16.count, length: 0))
        put([.html: "<b>paper</b>", .string: "paper"])
        step(list) { Check.expect(list.paste(from: board), "formatted content is handled") }
        Check.equal(markdown(list), "- Buy **paper**", "words join the list item they are pasted into")
        list.undo(nil)
        Check.equal(markdown(list), "- Buy ", "a paste is undone in one step")

        let page = editor("")
        put([.html: "<p>Run <b>this</b> first:</p><pre><code># then install\nmake</code></pre><ul><li>Done</li></ul>",
             .string: "Run this first:\n# then install\nmake\n- Done"])
        step(page) { _ = page.paste(from: board) }
        Check.equal(markdown(page), "Run **this** first:\n\n```\n# then install\nmake\n```\n\n- Done", "a page with a shell comment and a list keeps its formatting")
        for wrapper in ["div", "pre"] {
            let markdownSource = editor("")
            put([.html: "<\(wrapper)><span style='color:#0000ff'># Title</span><br><span>- One</span></\(wrapper)>", .string: "# Title\n- One"])
            step(markdownSource) { _ = markdownSource.paste(from: board) }
            Check.equal(markdown(markdownSource), "# Title\n- One", "Markdown copied from a code editor stays Markdown")
        }

        let link = editor("Read the guide today")
        link.setSelectedRange(NSRange(location: 9, length: 5))
        put([.string: "https://example.com/guide"])
        step(link) { _ = link.paste(from: board) }
        Check.equal(markdown(link), "Read the [guide](https://example.com/guide) today", "an address pasted over words links them")
        link.setSelectedRange(NSRange(location: 11, length: 0))
        Check.equal(link.currentLink?.target, "https://example.com/guide", "the link under the caret can be edited")
        step(link) { link.removeLink() }
        Check.equal(markdown(link), "Read the guide today", "a link is removed without selecting it")

        let source = editor("# Title\n- One **bold** item\nEnd")
        source.setSelectedRange(NSRange(location: 0, length: source.string.utf16.count))
        put([.foglioMarkdown: source.selectedMarkdown ?? ""])
        let copy = editor("")
        step(copy) { _ = copy.paste(from: board) }
        Check.equal(markdown(copy), "# Title\n- One **bold** item\nEnd", "copying between notes keeps the formatting")
        source.setSelectedRange((source.string as NSString).range(of: "bold item"))
        Check.equal(source.selectedMarkdown, "**bold** item", "part of a list item is copied as words")
        let code = editor("```\nlet a = 1\n```")
        code.setSelectedRange(NSRange(location: 3, length: 0))
        put([.html: "<b>x</b>", .string: "x"])
        Check.expect(!code.paste(from: board), "code takes plain text only")
        for body in ["See https://example.com/a_b_c now", "https://example.com/x_y.", "Go to https://example.com/a_(b)"] {
            Check.equal(markdown(editor(body)), body, "a plain address is saved as written")
        }
    }
    Check.suite("Editor paste — files and images") {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("foglio-paste-\(UUID())")
        try! FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let view = editor("Before")
        view.attachmentBaseURL = root.appendingPathComponent("library")
        view.setSelectedRange(NSRange(location: 6, length: 0))
        let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        board.clearContents()
        board.setData(image.representation(using: .png, properties: [:])!, forType: .png)
        step(view) { _ = view.paste(from: board) }
        let saved = markdown(view)
        Check.expect(saved.hasPrefix("Before\n![Pasted image.png](attachments/"), "a pasted image is stored in the library: \(saved)")
        view.undo(nil)
        Check.equal(markdown(view), "Before", "a pasted image can be undone")
        let file = root.appendingPathComponent("notes.txt")
        try! Data("Text".utf8).write(to: file)
        board.clearContents(); board.writeObjects([file as NSURL])
        step(view) { _ = view.paste(from: board) }
        Check.expect(markdown(view).contains("[notes.txt](attachments/"), "a copied file is attached")
        Check.expect(FileManager.default.fileExists(atPath: file.path), "the original file stays where it was")
    }
    Check.suite("Editor find — within the note") {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 500), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 600, height: 500)), view = editor("One two one")
        view.usesFindBar = true
        scroll.documentView = view
        window.contentView?.addSubview(scroll)
        Check.expect(NoteTextView.editing(in: window) == nil, "Find filters the page while no note has the focus")
        window.makeFirstResponder(view)
        Check.expect(NoteTextView.editing(in: window) === view, "Find searches the note that has the focus")
        view.showFind()
        Check.expect(scroll.isFindBarVisible, "the find bar opens above the note")
        Check.expect(NoteTextView.editing(in: window) === view, "the shortcut still belongs to the note from inside the find bar")
    }
    Check.suite("Editor tables — moving between cells") {
        let table = editor("| A | B |\n| --- | --- |\n| 1 | 2 |")
        table.setSelectedRange(NSRange(location: 0, length: 0))
        table.insertTab(nil)
        func selected() -> String { (table.string as NSString).substring(with: table.selectedRange()) }
        Check.equal(selected(), "B", "Tab selects the next cell")
        table.insertTab(nil); Check.equal(selected(), "1", "Tab continues on the next row")
        table.insertBacktab(nil); Check.equal(selected(), "B", "Shift-Tab goes back")
        table.insertTab(nil); table.insertTab(nil)
        step(table) { table.insertTab(nil); type(table, "3") }
        Check.equal(markdown(table), "| A | B |\n| --- | --- |\n| 1 | 2 |\n| 3 |  |", "Tab in the last cell adds a row")
    }
    Check.suite("Editor undo — random edits return exactly") {
        let bodies = ["", "First line\nSecond line", "# Title\n\n- One\n- Two\n\n1. A\n2. B\n3. C\n\n> Quote\n\nEnd",
                      "- One\n    - Two\n        1. Three\n        2. Four\n    - Five\n- [ ] Six\n    - [x] Seven", "Before\n```swift\nlet a = 1\n```\nAfter\n- [ ] Open\n- [x] Closed", "| A | B |\n| --- | --- |\n| 1 | 2 |\nAfter **bold** and [link](https://example.com)"]
        let styles: [NoteStyle] = [.body, .title, .heading, .bullet, .numbered, .checklist, .quote]
        var failures: [String] = [], changed = 0
        for seed in 1...120 {
            var state = UInt64(seed) &* 0x9E3779B97F4A7C15
            func random(_ limit: Int) -> Int {
                state ^= state << 13; state ^= state >> 7; state ^= state << 17
                return Int(state % UInt64(max(1, limit)))
            }
            let view = editor(bodies[seed % bodies.count])
            let original = markdown(view)
            var log: [String] = []
            for _ in 0..<14 {
                let length = view.string.utf16.count, start = random(length + 1)
                view.setSelectedRange(NSRange(location: start, length: random(3) == 0 ? random(min(12, length - start) + 1) : 0))
                let action = random(17)
                log.append("\(action)@\(view.selectedRange())")
                step(view) {
                    switch action {
                    case 0, 1: type(view, "word ")
                    case 2: view.insertNewline(nil)
                    case 3: view.deleteBackward(nil)
                    case 4: view.deleteForward(nil)
                    case 5: view.applyStyle(styles[random(styles.count)])
                    case 6: view.toggleInline(InlineFormat.allCases[random(InlineFormat.allCases.count)])
                    case 7: view.toggleChecklistAtCaret()
                    case 8: view.insertMarkdown("**Pasted** text\n- item")
                    case 9: view.execute([.divider, .codeBlock, .table][random(3)])
                    case 11: view.nestSelection(by: random(2) == 0 ? 1 : -1)
                    case 12: view.moveLines(up: random(2) == 0)
                    case 13: view.clearFormatting()
                    case 14: view.insertTab(nil)
                    case 15:
                        put([.html: ["<b>web</b> text", "<ul><li>One<ul><li>Two</li></ul></li></ul>", "<h1>Head</h1><p>Body</p>"][random(3)], .string: "web"])
                        _ = view.paste(from: board)
                    case 16: view.removeLink()
                    default: view.editTable([.addRow, .addColumn, .deleteRow][random(3)])
                    }
                }
            }
            let final = markdown(view)
            if final != original { changed += 1 }
            while view.undoManager!.canUndo { view.undo(nil) }
            if markdown(view) != original { failures.append("undo, seed \(seed): \(log)\n    \(original.debugDescription)\n    \(markdown(view).debugDescription)") }
            while view.undoManager!.canRedo { view.redo(nil) }
            if markdown(view) != final { failures.append("redo, seed \(seed): \(log)\n    \(final.debugDescription)\n    \(markdown(view).debugDescription)") }
        }
        Check.expect(changed > 110, "the edits really change the text (\(changed) of 120 runs)")
        failures.prefix(3).forEach { print($0) }
        Check.equal(failures.count, 0, "120 runs of mixed edits undo to the original and redo to the result")
    }
}
