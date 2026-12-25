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
                let action = random(15)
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
