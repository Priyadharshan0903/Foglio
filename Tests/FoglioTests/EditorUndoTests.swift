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
    Check.suite("Editor undo — random edits return exactly") {
        let bodies = ["", "First line\nSecond line", "# Title\n\n- One\n- Two\n\n1. A\n2. B\n3. C\n\n> Quote\n\nEnd",
                      "Before\n```swift\nlet a = 1\n```\nAfter\n- [ ] Open\n- [x] Closed", "| A | B |\n| --- | --- |\n| 1 | 2 |\nAfter **bold** and [link](https://example.com)"]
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
                let action = random(11)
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
