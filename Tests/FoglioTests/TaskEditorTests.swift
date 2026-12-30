import AppKit
import SwiftUI
@testable import FoglioCore

@MainActor
func taskEditorTests() {
    Check.suite("Task dropdowns — search and keyboard navigation") {
        var selected = ""
        let panel = DropdownPanel(title: "Project", theme: .dark, search: "Find project",
                                  add: { selected = $0 }, options: [
            DropdownOption("No project", enabled: false) {},
            DropdownOption("Studio") { selected = "studio-id" },
            DropdownOption("Research") { selected = "research-id" }
        ], close: {})
        let exact = panel.rows(matching: " studio ")
        Check.equal(exact.count, 1, "an existing project does not get a duplicate creation action")
        exact.first?.action()
        Check.equal(selected, "studio-id", "filtered options keep their original actions")
        panel.rows(matching: "  New project  ").last?.action()
        Check.equal(selected, "New project", "new values are trimmed before insertion")
        Check.equal(DropdownPanel.nextIndex(in: panel.options, from: 2, direction: 1), 1,
                    "down wraps and skips disabled actions")
        Check.equal(DropdownPanel.nextIndex(in: panel.options, from: 1, direction: -1), 2,
                    "up wraps and skips disabled actions")
        Check.expect(DropdownPanel.nextIndex(in: [], from: 0, direction: 1) == nil, "empty searches have no cursor target")

        let menu = NativeMenu.make([
            DropdownOption("Low", .chevronDown, selected: true) { selected = "low" },
            DropdownOption("Low", enabled: false) {},
            DropdownOption("Checklist", hint: "⇧⌘7") { selected = "checklist" },
            DropdownOption("Toggle", hint: "⌘↩") {}
        ], theme: .dark)
        Check.expect(menu.items[0].state == .on && menu.items[2].state == .off, "the menu marks the current choice")
        Check.expect(menu.items[0].image != nil && !menu.items[1].isEnabled, "icons and unavailable choices reach the menu")
        Check.expect(menu.items[2].keyEquivalent == "7" && menu.items[2].keyEquivalentModifierMask == [.shift, .command]
                     && menu.items[3].keyEquivalent == "\r", "shortcuts are shown as native key equivalents")
        menu.performActionForItem(at: 2)
        Check.equal(selected, "checklist", "choosing an item runs its own action")
        let nested = NativeMenu.make([.submenu("Link", [DropdownOption("None") { selected = "none" }]), .divider, DropdownOption("Delete") {}], theme: .light)
        nested.items[0].submenu?.performActionForItem(at: 0)
        Check.expect(selected == "none" && nested.items[1].isSeparatorItem && nested.items.count == 3, "submenus and dividers reach the menu")

        let screen = NSRect(x: 0, y: 0, width: 1000, height: 800), size = NSSize(width: 280, height: 300)
        Check.equal(DropdownPlacement.topLeft(anchor: NSRect(x: 100, y: 500, width: 80, height: 30), size: size, screen: screen, window: screen),
                    NSPoint(x: 100, y: 496), "a panel opens under its control")
        Check.equal(DropdownPlacement.topLeft(anchor: NSRect(x: 900, y: 100, width: 80, height: 30), size: size, screen: screen, window: screen),
                    NSPoint(x: 700, y: 434), "near the corner it opens above and to the left")
        func x(_ anchor: NSRect, _ window: NSRect) -> CGFloat { DropdownPlacement.topLeft(anchor: anchor, size: size, screen: screen, window: window).x }
        let window = NSRect(x: 100, y: 0, width: 800, height: 800)
        Check.equal(x(NSRect(x: 560, y: 500, width: 100, height: 30), window), 380, "on the right half it lines up with the control's right edge")
        Check.equal(x(NSRect(x: 300, y: 500, width: 100, height: 30), window), 300, "on the left half it lines up with the left edge")
        Check.equal(x(NSRect(x: 560, y: 500, width: 1, height: 1), window), 560, "a menu at the caret opens to the right of it")
        Check.equal(x(NSRect(x: 800, y: 500, width: 1, height: 1), window), 521, "a menu at the caret stays inside the window")
        let tall = NSSize(width: 280, height: 700)
        Check.equal(DropdownPlacement.topLeft(anchor: NSRect(x: 100, y: 400, width: 80, height: 30), size: tall, screen: screen, window: screen).y,
                    700, "without room on either side it still fits the screen")
    }
    Check.suite("Task cards — click and drag lifecycle") {
        let card = TaskCardDragView(frame: NSRect(x: 0, y: 0, width: 280, height: 100))
        let id = UUID()
        card.taskID = id
        var opens = 0
        var activeDrag: UUID?
        card.onDragChanged = { activeDrag = $0 }
        var liftedSize: CGSize?
        card.onLift = { liftedSize = $0 }
        card.onOpen = { opens += 1 }
        func event(_ type: NSEvent.EventType, _ point: NSPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                              windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        let down = event(.leftMouseDown, NSPoint(x: 30, y: 30))
        let up = event(.leftMouseUp, NSPoint(x: 30, y: 30))
        card.mouseDown(with: down)
        Check.expect(card.isGrabbed, "pressing a card immediately shows the grabbing state")
        card.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: 31, y: 31)))
        card.mouseUp(with: up)
        Check.expect(!card.isGrabbed, "a regular click clears the grabbing state")
        Check.equal(opens, 1, "small pointer movements still open a task once")
        card.mouseDown(with: down)
        card.mouseUp(with: event(.leftMouseUp, NSPoint(x: 350, y: 30)))
        Check.equal(opens, 1, "releasing outside the card cancels the click")
        Check.equal(card.pasteboardItem().string(forType: .string), "foglio-task:\(id.uuidString)",
                    "native drags retain the board's existing transferable task payload")
        let session = NSDraggingSession()
        let operations = card.draggingSession(session, sourceOperationMaskFor: .withinApplication)
        Check.expect(operations.contains(.move) && operations.contains(.copy), "the board can negotiate a local drop")
        Check.expect(card.draggingSession(session, sourceOperationMaskFor: .outsideApplication).isEmpty,
                     "task cards cannot be moved into another application")
        for operation in [NSDragOperation.move, []] {
            card.mouseDown(with: down)
            card.draggingSession(session, willBeginAt: .zero)
            Check.equal(liftedSize, card.bounds.size, "lifting provides the actual card dimensions for its placeholder")
            Check.equal(activeDrag, id, "destinations receive the native drag source identity")
            Check.expect(card.isDragging, "starting a drag switches to the grabbing state")
            card.mouseUp(with: up)
            Check.equal(opens, 1, "dragging does not also open the task editor")
            card.draggingSession(session, endedAt: .zero, operation: operation)
            Check.expect(activeDrag == nil, "drop and cancellation clear destination insertion markers")
            Check.expect(!card.isDragging, "both a completed drop and cancellation clear the grabbing state")
            Check.expect(!card.isGrabbed, "ending or cancelling a drag releases the grab cursor")
            card.mouseUp(with: up)
            Check.equal(opens, 1, "the release after a finished drag cannot open the editor")
        }
    }

    Check.suite("Task dragging — full-size Retina preview") {
        let size = CGSize(width: 280, height: 160)
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 560, pixelsHigh: 320,
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                      isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let preview = TaskCardDragImage.make(bitmap: bitmap, size: size)
        Check.equal(bitmap.size, size, "Retina pixel dimensions do not resize the lifted card")
        let frame = TaskCardDragImage.frame(for: CGRect(origin: .zero, size: size))
        Check.equal(preview.size, frame.size, "the native image and drag frame use identical point dimensions")
        Check.equal(frame.insetBy(dx: TaskCardDragImage.margin, dy: TaskCardDragImage.margin),
                    CGRect(origin: .zero, size: size), "shadow padding preserves the card's position under the cursor")
    }

    Check.suite("Task board — native source survives placeholder and cancellation") {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("foglio-drag-lifecycle-\(UUID())")
        let suite = "FoglioDragLifecycle-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
        let store = Store(root: root); store.load()
        store.addTask(TaskItem(label: "Review the launch checklist", lane: .priority))
        store.addTask(TaskItem(label: "Prepare the welcome page", lane: .priority))
        let state = AppState(defaults: defaults)
        state.section = .tasks; state.taskLayout = .board; state.themeMode = .dark
        let host = NSHostingView(rootView: TasksView(state: state, store: store))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1400, height: 780),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        defer { window.close() }
        func settle() {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.25))
            host.layoutSubtreeIfNeeded()
        }
        func sources(_ view: NSView) -> [TaskCardDragView] {
            (view as? TaskCardDragView).map { [$0] } ?? view.subviews.flatMap { sources($0) }
        }
        settle()
        let order = store.manuallyOrderedTasks.map(\.id)
        let source = sources(host).first { $0.taskID == order.first }
        Check.expect(source != nil, "the real board mounts a native source for the fictional task")
        if let source {
            let size = source.bounds.size
            Check.expect(size.width > 100 && size.height > 40, "the lifted source has its actual card dimensions")
            if let path = ProcessInfo.processInfo.environment["FOGLIO_TASK_PREVIEWS"],
               let bitmap = host.bitmapImageRepForCachingDisplay(in: source.convert(source.bounds, to: host)) {
                host.cacheDisplay(in: source.convert(source.bounds, to: host), to: bitmap)
                let image = TaskCardDragImage.make(bitmap: bitmap, size: size)
                if let data = image.tiffRepresentation, let png = NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]) {
                    try! FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
                    try! png.write(to: URL(fileURLWithPath: path).appendingPathComponent("native-drag-card-dark.png"))
                }
            }
            let session = NSDraggingSession()
            source.draggingSession(session, willBeginAt: .zero)
            settle()
            Check.expect(sources(host).contains { $0 === source }, "reflow retains the original native drag source until the session ends")
            Check.equal(store.manuallyOrderedTasks.map(\.id), order, "lifting and reserving a slot do not save an order change")
            if let path = ProcessInfo.processInfo.environment["FOGLIO_TASK_PREVIEWS"],
               let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                try! FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
                host.cacheDisplay(in: host.bounds, to: bitmap)
                try! bitmap.representation(using: .png, properties: [:])!.write(to:
                    URL(fileURLWithPath: path).appendingPathComponent("native-lift-dark.png"))
            }
            source.draggingSession(session, endedAt: .zero, operation: [])
            settle()
            Check.expect(!source.isDragging, "cancelling completes the source lifecycle")
            Check.equal(sources(host).first { $0.taskID == source.taskID }?.bounds.size, size,
                        "cancelling restores the full card at its original size")
            Check.equal(store.manuallyOrderedTasks.map(\.id), order, "cancelling leaves persisted ordering untouched")
        }
    }

    Check.suite("Task editor — outside-click preference") {
        let suite = "FoglioTaskCloseTest-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let state = AppState(defaults: defaults)
        Check.equal(state.taskPlacement, .drawer, "tasks open in the side panel by default")
        state.taskPlacement = .dialog
        Check.equal(AppState(defaults: defaults).taskPlacement, .dialog, "the dialog survives a relaunch")
        let window = CGSize(width: 900, height: 700)
        Check.equal(PanelPlacement.center(CGSize(width: 1200, height: 900)).size(in: window), CGSize(width: 868, height: 612),
                    "a dialog stays inside a small window")
        Check.equal(PanelPlacement.trailing(width: 1200).size(in: window), CGSize(width: 900, height: 700), "the side panel fills the height and no more than the width")
        Check.equal(state.sidePanelWidth, AppState.sidePanelWidths.ideal, "the side panel starts at its usual width")
        state.sidePanelWidth = 720
        Check.equal(AppState(defaults: defaults).sidePanelWidth, 720, "a dragged side panel width survives a relaunch")
        defaults.set(5000.0, forKey: "sidePanelWidth")
        Check.equal(AppState(defaults: defaults).sidePanelWidth, AppState.sidePanelWidths.max, "a stored width is kept within the limits")
        Check.equal(AppState.clampedSidePanelWidth(10), AppState.sidePanelWidths.min, "dragging cannot shrink the panel below its minimum")
        let taken = SubItemColumn.narrow.compactMap(\.width).reduce(0, +)
        Check.expect(AppState.sidePanelWidths.min - taken >= 180 && SubItemColumn.narrow.contains(.title), "sub-item titles keep their room in the narrowest panel")
        Check.expect(state.closeTaskOnOutsideClick, "outside-click dismissal is enabled by default")
        state.closeTaskOnOutsideClick = false
        Check.expect(!AppState(defaults: defaults).closeTaskOnOutsideClick, "opting out survives a relaunch")
        state.closeTaskOnOutsideClick = true
        Check.expect(AppState(defaults: defaults).closeTaskOnOutsideClick, "opting back in survives a relaunch")
    }

    Check.suite("Task editor — one draft at a time") {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("foglio-editor-\(UUID())")
        let suite = "FoglioEditorTest-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
        let store = Store(root: root); store.load()
        for name in ["First", "Second"] { store.addTask(TaskItem(label: name, lane: store.defaultLane)) }
        let first = store.tasks.first { $0.label == "First" }!, second = store.tasks.first { $0.label == "Second" }!
        let state = AppState(defaults: defaults)
        state.openTask(first)
        state.taskDraftChanged = true
        state.openTask(second); state.createTask(in: store)
        Check.equal(state.taskEdit?.id, first.id, "nothing replaces the task being edited")
        Check.expect(state.taskDraftChanged, "a blocked request keeps the draft marked as unsaved")
        Check.expect(state.taskSwitch?.id == second.id && state.taskSwitchRequests == 1, "a task picked beside the side panel is handed to its editor")
        state.taskPlacement = .dialog
        state.openTask(first); state.openTask(second)
        Check.equal(state.taskSwitchRequests, 1, "a dialog covers the page, so nothing is handed to it")
        state.taskPlacement = .drawer
        state.closeTask()
        Check.expect(state.taskEdit == nil && !state.taskDraftChanged, "closing clears the draft")

        // Hosted in the real window content, without showing it.
        state.section = .tasks
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1240, height: 780), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let calendar = CalendarSource(defaults: defaults, cacheRoot: root.appendingPathComponent("calendar"))
        window.contentView = NSHostingView(rootView: MainWindowView(state: state, store: store, calendar: calendar))
        defer { window.close() }
        func settle(_ seconds: Double = 0.3, until done: () -> Bool = { false }) {
            let end = Date().addingTimeInterval(seconds)
            repeat { window.contentView?.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.02)) } while !done() && Date() < end
        }
        settle()
        state.openTask(second)
        settle(2) { store.editingTaskIds.contains(second.id) }
        Check.expect(store.editingTaskIds.contains(second.id), "agents can't edit a task while its editor is open")
        state.openTask(first)
        settle(2) { state.taskEdit?.id == first.id }
        Check.equal(state.taskEdit?.id, first.id, "an unchanged task gives way to one picked beside the side panel")
        state.requestTaskClose()
        settle(2) { state.taskEdit == nil && store.editingTaskIds.isEmpty }
        Check.expect(state.taskEdit == nil, "an unchanged task closes without asking")
        Check.expect(store.editingTaskIds.isEmpty, "agents can edit the task again once it closes")
        state.openTask(second)
        settle(2) { store.editingTaskIds.contains(second.id) }
        store.addTask(TaskItem(label: "Third", lane: store.defaultLane, blockedBy: [second.id]))
        settle(0.5)
        Check.expect(!state.taskDraftChanged, "a link added elsewhere is not an edit made in the open editor")
        state.requestTaskClose()
        settle(2) { state.taskEdit == nil && store.editingTaskIds.isEmpty }
        Check.expect(state.taskEdit == nil, "so the task still closes without asking")
        Check.equal(store.tasks.first { $0.label == "Third" }?.blockedBy, [second.id], "and the new link stays")
        // The editor merges labels that differ only by case, so this opens with a change.
        var draft = second; draft.labels = ["Plan", "plan"]
        state.openTask(draft)
        settle(2) { state.taskDraftChanged }
        Check.expect(state.taskDraftChanged, "an edited draft counts as unsaved")
        state.openTask(first); settle()
        Check.equal(state.taskEdit?.id, second.id, "unsaved changes are confirmed before another task opens")
        if let sheet = window.attachedSheet { window.endSheet(sheet) }
        state.requestTaskClose(); settle()
        Check.equal(state.taskEdit?.id, second.id, "unsaved changes are confirmed before closing")
        if let sheet = window.attachedSheet { window.endSheet(sheet) }
        state.closeTask(); settle()
    }
}

/// Everything about choosing a person that needs no server.
@MainActor
func personFieldTests() {
    Check.suite("Choosing a person — order, keyboard and no match") {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("foglio-people-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = Store(root: root, teamKey: "PLAT"); store.load()
        let names = ["Mara Lind", "Tamar Ode", "Olga Marsh", "Ann-Marie Voss", "Zoë Marek", "Élodie Brun", "Zoë Marek"]
        let people = names.enumerated().map { TeamPerson(id: UUID(), name: $1, email: "p\($0)@north.example", isCurrentUser: $1 == "Zoë Marek" && $0 == 4) }
        _ = store.setPeople(people)
        var chosen: Assignee?
        @MainActor func panel(_ selection: Assignee) -> DropdownPanel {
            DropdownPanel(title: "Assignee", theme: .light, search: "Find a person", bestFirst: true, noMatches: "Nobody on this team matches",
                          options: PersonField.options(store: store, selection: selection) { chosen = $0 }, close: {})
        }
        let all = panel(.nobody)
        Check.equal(all.options.map(\.title), ["Zoë Marek", "Ann-Marie Voss", "Élodie Brun", "Mara Lind", "Olga Marsh", "Tamar Ode", "Zoë Marek", "Unassigned"],
                    "you are first, then everyone by name, and unassigned is last")
        Check.equal(all.rows(matching: "mar").map(\.title), ["Mara Lind", "Zoë Marek", "Ann-Marie Voss", "Olga Marsh", "Zoë Marek", "Tamar Ode"],
                    "names that start with the text come first, then later words, then the rest")
        Check.equal(all.rows(matching: "elo").map(\.title), ["Élodie Brun"], "accents do not matter")
        Check.equal(all.rows(matching: "zoë m").map(\.hint), ["p4@north.example", "p6@north.example"], "an email tells two people with one name apart")
        Check.expect(all.rows(matching: "mara").first?.hint == nil, "other people have none")
        Check.expect(all.rows(matching: "bob").isEmpty && all.rows(matching: "unass").isEmpty, "other text gives nobody to choose")

        @MainActor func press(_ keys: [UInt16], typing text: String = "", selection: Assignee = .nobody) -> Assignee? {
            chosen = nil
            let host = NSHostingView(rootView: panel(selection))
            let window = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 420), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.contentView = host
            window.makeKeyAndOrderFront(nil)
            @MainActor func wait() { host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.15)) }
            for _ in 0..<10 where !(window.firstResponder is NSTextView) { wait() }
            wait()
            if !text.isEmpty { (window.firstResponder as? NSTextView)?.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0)); wait() }
            for key in keys {
                let characters = [36: "\r", 125: "\u{F701}", 126: "\u{F700}"][key]!
                window.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                  characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: key)!)
                wait()
            }
            window.orderOut(nil); window.contentView = nil; window.close()
            return chosen
        }
        let enter: UInt16 = 36, down: UInt16 = 125, up: UInt16 = 126
        // Without an active app, the first window of the run does not focus its field.
        _ = press([])
        Check.equal(press([enter]), .person(people[4].id), "with nobody assigned, Return picks the first person and not Unassigned")
        Check.equal(press([enter], selection: .person(people[0].id)), .person(people[0].id), "the current assignee is highlighted")
        Check.equal(press([enter], selection: .name("Benny")), .person(people[4].id), "an old typed name highlights the first person")
        Check.equal(press([down, down, enter]), .person(people[5].id), "the arrow keys move through the list")
        Check.equal(press([up, enter]), .nobody, "and up from the top reaches Unassigned")
        Check.equal(press([down, enter], typing: "mar"), .person(people[4].id), "arrows work among the matches")
        Check.equal(press([enter], typing: "mar"), .person(people[0].id), "Return picks the best match")
        Check.equal(press([enter], typing: "bob"), nil, "without a match Return does nothing")

        store.addTask(TaskItem(label: "Typed", assignee: "Benny"))
        openAndSave(store.tasks[0], in: store)
        Check.equal(store.tasks[0].assignedTo, .name("Benny"), "saving a task keeps an old typed name")
    }
}

/// A test runs without an active app, and only a key window sends keys to its text field.
private final class KeyWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var canBecomeKey: Bool { true }
}
