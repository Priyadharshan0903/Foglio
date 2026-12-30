import AppKit
import SwiftUI
@testable import FoglioCore

/// Every page in a light and a dark palette, with isolated fictional data.
/// Set FOGLIO_PAGE_PREVIEWS to an output folder, and optionally
/// FOGLIO_PAGE_PREVIEW_ONLY to a page name. FOGLIO_SAMPLE_LIBRARY writes a
/// library with sample data to a new folder, for trying the app. With
/// FOGLIO_SAMPLE_UPDATE it also adds missing sample data to an existing one.
@MainActor
func renderPagePreviewsIfRequested() {
    let environment = ProcessInfo.processInfo.environment
    if let sample = environment["FOGLIO_SAMPLE_LIBRARY"] {
        let new = !FileManager.default.fileExists(atPath: sample)
        if new || environment["FOGLIO_SAMPLE_UPDATE"] != nil {
            let store = Store(root: URL(fileURLWithPath: sample)); store.load()
            if new { PageFixture.fill(store) }
            try! SampleLibrary.add(to: store); store.flushPendingSaves()
            try! PageFixture.meetings.write(toFile: sample + "/meetings.ics", atomically: true, encoding: .utf8)
        }
    }
    guard let path = environment["FOGLIO_PAGE_PREVIEWS"] else { return }
    let only = environment["FOGLIO_PAGE_PREVIEW_ONLY"].map { $0.split(separator: ",").map(String.init) }
    Typo.registerBundledFonts()
    let output = URL(fileURLWithPath: path)
    try! FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("foglio-pages-\(UUID())")
    let suite = "FoglioPages-\(UUID())"
    let defaults = UserDefaults(suiteName: suite)!
    defer { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
    let store = Store(root: root); store.load()
    let calendar = CalendarSource(defaults: defaults, cacheRoot: root.appendingPathComponent("calendar"))
    let state = AppState(defaults: defaults)
    PageFixture.fill(store)
    let feed = root.appendingPathComponent("meetings.ics")
    try! PageFixture.meetings.write(to: feed, atomically: true, encoding: .utf8)
    calendar.backend = .file; calendar.chooseImport(at: feed)

    func render<Content: View>(_ name: String, width: CGFloat = 1240, height: CGFloat = 780, _ content: Content) {
        if let only, !only.contains(where: name.hasPrefix) { return }
        let host = NSHostingView(rootView: content)
        let window = ActiveWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.7)); host.layoutSubtreeIfNeeded()
        if let distance = environment["FOGLIO_PAGE_PREVIEW_SCROLL"].flatMap(Double.init) { scroll(host, by: distance) }
        if environment["FOGLIO_PAGE_PREVIEW_LIVE"] != nil, let image = liveImage(of: window) {
            try! NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
                .write(to: output.appendingPathComponent(name + ".png"))
        } else if let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try! bitmap.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(name + ".png"))
        }
        window.close()
    }
    func page(_ name: String, _ section: FoglioCore.Section, prepare: () -> Void = {}) {
        for mode in [ThemeMode.dark, .light] {
            state.section = section; state.themeMode = mode; prepare()
            render("\(name)-\(mode.rawValue)", MainWindowView(state: state, store: store, calendar: calendar))
        }
        render("\(name)-compact", width: 900, height: 700, MainWindowView(state: state, store: store, calendar: calendar))
    }

    render("buttons", width: 1180, height: CGFloat(ThemeMode.allCases.count) * 96, VStack(spacing: 0) {
        ForEach(ThemeMode.allCases) { mode in
            VStack(spacing: 10) {
                ForEach([true, false], id: \.self) { enabled in
                    HStack(spacing: 10) {
                        Text(enabled ? mode.label : "Disabled").foregroundStyle(mode.theme.text).frame(width: 80, alignment: .leading)
                        ForEach(AccentColor.allCases) { accent in
                            Button(accent.label) {}.buttonStyle(.primaryAction).environment(\.theme, mode.theme(accent: accent))
                        }
                        Button("Secondary") {}.buttonStyle(.secondaryAction)
                        Spacer(minLength: 0)
                    }.disabled(!enabled)
                }
            }
            .padding(.horizontal, 20).frame(height: 96).background(mode.theme.page)
            .tint(mode.theme.accentDeep).environment(\.theme, mode.theme)
        }
    })
    for mode in [ThemeMode.paper, .midnight] {
        state.section = .today; state.themeMode = mode; state.accent = mode == .paper ? .orange : .violet
        render("today-\(mode.rawValue)", MainWindowView(state: state, store: store, calendar: calendar))
    }
    state.accent = .blue
    page("today", .today)
    page("search", .today) { state.searching = true }
    page("search-board", .tasks) { state.taskLayout = .board; state.searching = true }
    page("notes", .notes)
    page("notes-folders", .notes) { state.noteFoldersVisible = true }
    state.noteFoldersVisible = false
    page("notes-empty", .notes) { state.showFolder(store.addFolder(named: "Invoices")) }
    store.deleteFolder(Folder("Invoices")); state.showFolder(nil)
    page("notes-filter", .notes) { state.search = "nothing like this" }
    page("notes-select", .notes) { state.search = ""; state.selectingNotes = true; state.noteSelection = Set(store.notes.prefix(2).map(\.id)) }
    state.section = .notes; state.endNoteSelection()
    render("notes-wide", width: 1720, height: 780, MainWindowView(state: state, store: store, calendar: calendar))
    page("notes-deleted", .notes) { state.showingDeletedNotes = true }
    state.section = .today; state.endNoteSelection()
    page("board", .tasks) { state.taskLayout = .board }
    let sampleStore = Store(root: root.appendingPathComponent("sample")); sampleStore.load()
    try! SampleLibrary.add(to: sampleStore)
    func samplePage(_ name: String, width: CGFloat = 1440, height: CGFloat = 860) {
        for mode in [ThemeMode.dark, .light] {
            state.section = .tasks; state.taskLayout = .board; state.themeMode = mode
            render("\(name)-\(mode.rawValue)", width: width, height: height, MainWindowView(state: state, store: sampleStore, calendar: calendar))
        }
    }
    samplePage("sample-board")
    if let story = sampleStore.tasks.first(where: { task in task.kind == .story && sampleStore.tasks.contains { $0.parentID == task.id } }) {
        state.openTask(story); samplePage("sample-story")
        // Tall enough to show the sub-items below the description.
        samplePage("sub-items", height: 1300)
        state.sidePanelWidth = AppState.sidePanelWidths.min; samplePage("sub-items-narrow", height: 1300)
        state.appearance.textScale = 1.3; samplePage("sub-items-large", height: 1500); state.appearance.textScale = 1
        state.sidePanelWidth = AppState.sidePanelWidths.max; samplePage("sub-items-wide", height: 1300)
        state.sidePanelWidth = AppState.sidePanelWidths.ideal; state.closeTask()
    }
    samplePage("sample-compact", width: 900, height: 700)
    samplePage("sample-wide", width: 1640, height: 700)
    if let status = sampleStore.statuses.first(where: { !$0.isBuiltIn }) {
        render("sample-status-delete", width: 820, height: 300, HStack(alignment: .top, spacing: 0) {
            ForEach([ThemeMode.light, .dark]) { TaskStatusDeletion(status: status, store: sampleStore, theme: $0.theme) }
        })
        render("sample-status-manager", width: 600, height: 620, TaskStatusManager(store: sampleStore, theme: ThemeMode.light.theme))
    }
    for grouping in [TaskGrouping.story, .assignee] {
        state.taskGrouping = grouping
        samplePage("sample-group-\(grouping.rawValue)")
    }
    state.taskGrouping = .none
    var chosen = TaskFilter(); chosen.people = [.name("Jonah")]; chosen.kinds = [.bug, .subBug]
    render("sample-filters", width: 1000, height: 150, VStack(spacing: 0) {
        ForEach([ThemeMode.light, .dark]) { mode in
            TaskFilterBar(state: state, store: store, tasks: sampleStore.tasks, filter: .constant(chosen), active: true, more: [], clear: {}) { _ in }
                .frame(height: 74, alignment: .top).background(mode.theme.page).environment(\.theme, mode.theme)
        }
    })
    page("editor", .tasks) {
        if let task = store.tasks.first(where: { !($0.blockedBy ?? []).isEmpty }) { state.openTask(task) }
    }
    if let item = store.tasks.first(where: { $0.kind == .subBug }) { state.showRelatedTask(item) }
    page("sub-item", .tasks)
    if let task = store.tasks.first(where: { !($0.blockedBy ?? []).isEmpty }) { state.showRelatedTask(task) }
    state.taskPlacement = .dialog
    page("dialog", .tasks)
    // Tall enough for every section under the description.
    for mode in [ThemeMode.dark, .light] {
        state.themeMode = mode
        render("sections-\(mode.rawValue)", height: 1240, MainWindowView(state: state, store: store, calendar: calendar))
    }
    state.taskPlacement = .drawer; state.closeTask()
    page("new-task", .tasks) { state.createTask(in: store) }
    state.closeTask()
    render("style-settings", width: 1000, height: 1360, SettingsView(state: state, store: store).environment(\.theme, state.theme))
    render("style-settings-compact", width: 648, height: 900, SettingsView(state: state, store: store).environment(\.theme, state.theme))
    state.themeMode = .light
    state.appearance.customAccent = 0x9A3B2E; state.appearance.cornerRadius = 2; state.appearance.spacing = 0.9
    state.appearance.lineStrength = 2; state.appearance.laneTint = 0.12; state.appearance.interfaceFont = .serif
    for (role, hex) in [(ColorRole.background, UInt32(0xFBF6EC)), (.sidebar, 0x24312B), (.text, 0x2A2118), (.inProgress, 0x9A5B00)] {
        state.appearance.setColor(hex, for: role, in: .light)
    }
    render("custom-board", MainWindowView(state: state, store: store, calendar: calendar))
    render("custom-settings", width: 1000, height: 1360, SettingsView(state: state, store: store).environment(\.theme, state.theme))
    state.appearance = Appearance()
    render("text-settings", width: 1000, height: 860, SettingsView(state: state, store: store, initialPane: .text).environment(\.theme, state.theme))
    state.appearance.textScale = 1.3; state.appearance.interfaceFont = .system; state.appearance.noteFont = .serif; state.appearance.noteSize = 18
    render("text-settings-large", width: 1000, height: 1000, SettingsView(state: state, store: store, initialPane: .text).environment(\.theme, state.theme))
    page("large", .tasks) { state.taskLayout = .board }
    page("large-notes", .notes)
    page("large-today", .today)
    page("large-calendar", .calendar)
    page("large-timeline", .tasks) { state.taskLayout = .timeline }
    page("large-list", .tasks) { state.taskLayout = .list }
    state.appearance = Appearance()
    page("list", .tasks) { state.taskLayout = .list }
    page("project", .tasks) {
        state.taskLayout = .board
        state.taskProject = "Letterpress"
        // A drawn logo, wider than it is tall.
        let logo = NSImage(size: NSSize(width: 120, height: 90), flipped: false) { rect in
            NSColor.systemTeal.setFill(); NSBezierPath(ovalIn: rect).fill()
            NSColor.white.setFill(); NSBezierPath(ovalIn: rect.insetBy(dx: 36, dy: 20)).fill()
            return true
        }
        let file = store.root.appendingPathComponent("logo.tiff")
        try! logo.tiffRepresentation!.write(to: file)
        try! store.setProjectLogo("Letterpress", from: file)
    }
    page("timeline", .tasks) { state.taskLayout = .timeline }
    page("calendar", .calendar) { state.calendarScope = .week }
    page("calendar-day", .calendar) { state.calendarScope = .day }
    page("calendar-month", .calendar) { state.calendarScope = .month }
    // Event sizes from a narrow week with overlaps to a wide one, ahead and past.
    let blocks: [(String, CGFloat, CGFloat)] = [("Photography", 34, 109), ("Photography", 60, 109), ("Printer visit", 60, 53), ("Stand-up", 60, 25),
                                                ("Stand-up", 122, 25), ("Launch check", 122, 39), ("Client presentation", 122, 81), ("Catalogue review", 78, 53)]
    render("calendar-blocks", width: 760, height: 520, VStack(spacing: 0) {
        ForEach([ThemeMode.light, .dark]) { mode in
            VStack(spacing: 10) {
                ForEach([1.0, -30], id: \.self) { hours in
                    HStack(alignment: .top, spacing: 8) {
                        ForEach(blocks.indices, id: \.self) { index in
                            let (title, width, height) = blocks[index], start = Date().addingTimeInterval(hours * 3600)
                            EventBlock(event: DayEvent(id: "\(index)", title: title, start: start, end: start.addingTimeInterval(3600), location: "", organizer: "—", attendees: [], calendar: "Studio"),
                                       mark: Mark.allCases[index % Mark.allCases.count], size: CGSize(width: width, height: height)).frame(width: width, height: height)
                        }
                    }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).background(mode.theme.page).environment(\.theme, mode.theme)
        }
    })
    let guests = ["Mira Olsen", "Jonah Beck", "Priya Shah", "Tom Avery", "Lena Fox", "Sam Reed", "Ida Holm", "Noor Aziz"]
    for (name, start, place, people) in [("call", -20, "https://meet.google.com/abc-defg-hij", guests), ("room", -300, "Meeting room 2", [])] {
        let event = DayEvent(id: name, title: name == "call" ? "Design review of the spring collection" : "Stand-up", start: Date().addingTimeInterval(Double(start) * 60),
                             end: Date().addingTimeInterval(Double(start + 90) * 60), location: place, organizer: people.first ?? "—", attendees: people, calendar: "Studio")
        render("calendar-event-\(name)", width: 880, height: 560, HStack(alignment: .top, spacing: 0) {
            ForEach([ThemeMode.light, .dark]) { mode in
                EventDetailPanel(event: event, mark: .violet, actions: EventActions(open: { _ in }, takeNotes: { _ in }, addFollowUp: { _ in })) {}
                    .frame(width: 440).environment(\.theme, mode.theme)
            }
        })
    }
    for backend in CalendarBackend.allCases {
        let suite = "FoglioSetup-\(UUID())", defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let source = CalendarSource(defaults: defaults, cacheRoot: root.appendingPathComponent(suite))
        if backend == .file { source.backend = .file; source.chooseImport(at: feed) } else if backend == .subscription { source.backend = backend }
        render("calendar-setup-\(backend.rawValue)", width: 1240, height: 300, HStack(spacing: 0) {
            ForEach([ThemeMode.light, .dark]) { mode in
                CalendarSetup(calendar: source, theme: mode.theme).padding(20).frame(height: 300, alignment: .top).background(mode.theme.page)
            }
        })
    }
    if environment["FOGLIO_PAGE_PREVIEW_LIVE"] != nil && only == ["menus"] {
        for mode in [ThemeMode.light, .midnight] {
            let theme = mode.theme
            for (kind, right) in [("menu", false), ("menu", true), ("search", false), ("search", true), ("date", true)] {
                let reference = MenuAnchor.Reference()
                let options = TaskPriority.allCases.map { DropdownOption($0.label, image: $0.image(state.theme), selected: $0 == .high, enabled: $0 != .none) {} }
                let control = Text(kind).frame(width: kind == "menu" && right ? 70 : 150, height: 32).background(theme.field).background(MenuAnchor(reference: reference))
                    .dropdown(isPresented: .constant(kind != "menu")) {
                        if kind == "date" { ThemedDateCalendar(selection: .constant(Clock.now()), theme: theme, onClose: {}) } else {
                            DropdownPanel(title: "Labels", theme: theme, search: "Find or add labels", multiple: true, options: options, close: {})
                        }
                    }
                let window = ActiveWindow(contentRect: NSRect(x: 200, y: 300, width: 420, height: 460), styleMask: [.borderless], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.contentView = NSHostingView(rootView: VStack { control; Spacer() }.foregroundStyle(theme.text).padding(.vertical, 50).padding(.horizontal, 24)
                    .frame(width: 420, height: 460, alignment: right ? .topTrailing : .topLeading).background(theme.page).environment(\.theme, theme))
                let menu = kind == "menu" ? NativeMenu.make(options, theme: theme) : nil
                window.contentView?.layoutSubtreeIfNeeded()
                if let image = floatingImage(of: window, menu: menu.flatMap { menu in reference.view.map { (menu, $0) } }) {
                    try! NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
                        .write(to: output.appendingPathComponent("menus-\(kind)\(right ? "-right" : "")-\(mode.rawValue).png"))
                }
                window.close()
            }
        }
    }
    page("settings", .settings)
}

/// Drawn as the active window, because the system colours controls differently
/// in inactive ones, without taking focus from other apps.
final class ActiveWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
    @objc(hasKeyAppearance) func previewKeyAppearance() -> Bool { true }
    @objc(hasMainAppearance) func previewMainAppearance() -> Bool { true }
    @objc(_hasActiveAppearance) func previewActiveAppearance() -> Bool { true }
    @objc(_hasActiveControls) func previewActiveControls() -> Bool { true }
}

/// Moves every list down, to show what lies behind the page headers.
@MainActor
private func scroll(_ view: NSView, by distance: Double) {
    if let scroll = view as? NSScrollView, let document = scroll.documentView {
        let clip = scroll.contentView, end = document.frame.height - clip.bounds.height + clip.contentInsets.top
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: clip.bounds.minY + min(distance, max(0, end)))); scroll.reflectScrolledClipView(clip)
    }
    view.subviews.forEach { scroll($0, by: distance) }
}

/// Glass and materials are drawn by the window server, so they are missing from
/// `cacheDisplay`. This shows the window briefly and reads back its own image.
@MainActor
func liveImage(of window: NSWindow) -> CGImage? {
    showLive(window)
    return capture([window.windowNumber])
}

/// Only the given windows of this process, front to back.
private func capture(_ windows: [Int]) -> CGImage? {
    typealias Capture = @convention(c) (CGRect, CFArray, UInt32) -> Unmanaged<CGImage>?
    guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImageFromArray") else { return nil }
    var ids = windows.map { UnsafeRawPointer(bitPattern: $0) }
    let ignoreFrame: UInt32 = 1
    return unsafeBitCast(symbol, to: Capture.self)(.null, CFArrayCreate(nil, &ids, ids.count, nil), ignoreFrame)?.takeRetainedValue()
}

/// A control with its menu or panel open, both read back together.
@MainActor
private func floatingImage(of window: NSWindow, menu: (NSMenu, NSView)?) -> CGImage? {
    showLive(window)
    guard let (menu, view) = menu else {
        return capture((window.childWindows ?? []).map(\.windowNumber) + [window.windowNumber])
    }
    var image: CGImage?
    let before = Set(NSApp.windows.map(\.windowNumber))
    let timer = Timer(timeInterval: 0.6, repeats: false) { _ in
        MainActor.assumeIsolated {
            image = capture(NSApp.windows.filter { $0.isVisible && !before.contains($0.windowNumber) }.map(\.windowNumber) + [window.windowNumber])
            menu.cancelTrackingWithoutAnimation()
        }
    }
    RunLoop.main.add(timer, forMode: .common)
    NativeMenu.open(menu, below: view)
    return image
}

@MainActor
private func showLive(_ window: NSWindow) {
    window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
    window.titlebarAppearsTransparent = true; window.titleVisibility = .hidden
    window.orderFrontRegardless(); window.makeFirstResponder(nil)
    NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
    NotificationCenter.default.post(name: NSWindow.didBecomeMainNotification, object: window)
    RunLoop.main.run(until: Date().addingTimeInterval(0.7))
}

@MainActor
enum PageFixture {
    /// Today's five meetings, so a next one always exists, and a working week
    /// around them with two calendars and some overlaps.
    static var meetings: String {
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyyMMdd'T'HHmmss"
        let calendar = CalendarPeriod.calendar, today = calendar.startOfDay(for: Date()), monday = CalendarSource.week(containing: today).start
        func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: monday)! }
        let fixed: [(Date, Double, Double, String, String)] = [
            (today, 9.5, 0.5, "Stand-up", "Studio"), (today, 11, 1.5, "Design review", "Studio"), (today, 14, 1, "Supplier call", "Letterpress"),
            (today, 22, 1, "Planning", "Studio"), (today, 23, 0.75, "Launch check", "Studio")]
        let week: [(Date, Double, Double, String, String)] = [
            (day(0), 9.5, 0.5, "Stand-up", "Studio"), (day(0), 10, 1, "Sprint planning", "Studio"), (day(0), 14, 1.5, "Paper samples", "Letterpress"),
            (day(1), 9.5, 0.5, "Stand-up", "Studio"), (day(1), 11, 2, "Photography", "Studio"), (day(1), 12, 1, "Printer visit", "Letterpress"),
            (day(2), 9.5, 0.5, "Stand-up", "Studio"), (day(2), 13, 1, "Homepage copy", "Studio"), (day(2), 15.5, 1, "Budget check", "Personal"),
            (day(3), 10, 1.5, "Client presentation", "Studio"), (day(3), 15, 1, "Proof approval", "Letterpress"),
            (day(4), 10, 1, "Catalogue review", "Studio"), (day(5), 11, 1, "Market stall", "Personal"),
            (day(-6), 10, 1, "Kick-off", "Studio"), (day(9), 13, 1, "Returns policy", "Studio"), (day(10), 9, 1, "Delivery", "Letterpress")
        ].filter { $0.0 != today }
        return Dictionary(grouping: fixed + week, by: \.4).sorted { $0.key < $1.key }.map { name, rows in
            let events = rows.map { day, hour, length, title, _ in
                let begin = calendar.date(byAdding: .minute, value: Int(hour * 60), to: day)!
                return "BEGIN:VEVENT\r\nUID:\(title)\r\nDTSTART:\(stamp.string(from: begin))\r\nDTEND:\(stamp.string(from: begin.addingTimeInterval(length * 3600)))\r\nSUMMARY:\(title)\r\nLOCATION:https://meet.google.com/abc-defg-hij\r\nEND:VEVENT\r\n"
            }
            return "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nX-WR-CALNAME:\(name)\r\n" + events.joined() + "END:VCALENDAR\r\n"
        }.joined()
    }

    static func fill(_ store: Store) {
        let today = Calendar.current.startOfDay(for: Clock.now())
        func day(_ offset: Int) -> Date { Calendar.current.date(byAdding: .day, value: offset, to: today)! }
        let list = store.defaultLane
        let review = try! store.addStatus(name: "In review", category: .inProgress)
        let launch = TaskItem(label: "Launch the spring collection", lane: list,
                              meta: "Publish six product pages with final photography and pricing.\n\n- [x] Confirm pricing\n- [ ] Approve photography",
                              createdAt: day(-12), workflow: .inProgress, priority: .high, project: "Studio launch",
                              assignee: "Mira", labels: ["Release"], dueDate: day(9), estimate: 5, type: .story)
        store.addTask(launch)
        let rows: [(String, String, TaskPriority, String, String?, String, Int?, Int)] = [
            ("Review homepage copy", "in_progress", .urgent, "Studio launch", "Mira", "Copy", 0, -4),
            ("Send proofs to the printer", "todo", .high, "Letterpress", nil, "Print", 0, -3),
            ("Approve product photography", review.id, .high, "Studio launch", "Jonah", "Design", 2, -9),
            ("Update the returns policy", "todo", .normal, "Operations", nil, "Docs", 4, -2),
            ("Fix shipping rate totals", "in_progress", .normal, "Operations", "Priya", "Finance", 7, -6),
            ("Archive last season’s files", "backlog", .low, "Operations", nil, "Docs", nil, -1),
            ("Order paper samples", "todo", .normal, "Letterpress", "Jonah", "Print", 12, -1),
            ("Confirm launch date", "done", .normal, "Studio launch", "Mira", "Release", -2, -14)
        ]
        for row in rows.reversed() {
            let task = TaskItem(label: row.0, lane: list, createdAt: day(row.7), priority: row.2, project: row.3,
                                assignee: row.4, labels: [row.5], dueDate: row.6.map(day), estimate: 2,
                                parentID: row.3 == "Studio launch" ? launch.id : nil,
                                type: row.0.hasPrefix("Fix") || row.0.hasPrefix("Approve") ? .bug : row.0.hasPrefix("Update") ? .story : nil)
            store.addTask(task); store.setStatus(taskId: task.id, statusID: row.1)
        }
        var blocked = store.tasks.first { $0.id == launch.id }!
        blocked.blockedBy = [store.tasks.first { $0.label.hasPrefix("Approve") }!.id]
        blocked.relatedTo = [store.tasks.first { $0.label.hasPrefix("Order") }!.id]
        let files = FileManager.default.temporaryDirectory.appendingPathComponent("foglio-samples-\(UUID())", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: files) }
        try! FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        let photo = NSImage(size: NSSize(width: 160, height: 160), flipped: false) { rect in
            NSGradient(starting: .systemOrange, ending: .systemPink)!.draw(in: rect, angle: 60); return true
        }
        try! photo.tiffRepresentation!.write(to: files.appendingPathComponent("Spring cover.tiff"))
        try! Data("Product,Price\nPrint,24\n".utf8).write(to: files.appendingPathComponent("Final prices.csv"))
        blocked.attachments = try! store.copyAttachments(["Spring cover.tiff", "Final prices.csv"].map { files.appendingPathComponent($0) })
        store.update(blocked)
        let studio = store.addFolder(named: "Studio")!
        for (title, body, folder, pin) in [
            ("Supplier call", "Lead times moved to three weeks. Request the second quote in writing.\n\n- [x] Send the revised order\n- [ ] Request sample pack", Folder.scratch, nil as String?),
            ("Release checklist", "Freeze on Tuesday and publish on Wednesday.\n\n```swift\nlet pages = products.filter(\\.isReady)\npublish(pages)\n```", studio, nil),
            ("Launch plan", "Six product pages, one announcement and a mailing on the same day.\n\n## This week\n\n- [x] Agree the product list\n- [ ] Finish product pages\n    - [x] Copy\n    - [ ] Photography\n- [ ] Schedule the mailing\n\n## Order\n\n1. Product pages\n    1. Prices ==checked twice==\n    2. Stock levels\n2. Announcement\n    - Website\n    - Newsletter", studio, launch.label)
        ] { store.upsert(Note(title: title, body: body, folder: folder, pin: pin)) }
        dateNotes(in: store, day: day)
    }

    /// Adds older and deleted notes. The store stamps every edit with the
    /// present, so past dates arrive with an archive.
    private static func dateNotes(in store: Store, day: (Int) -> Date) {
        var archive = Exporter.archive(from: store)
        let ages = ["Launch plan": 0, "Release checklist": 1, "Supplier call": 4, "Welcome to Foglio": 45]
        for index in archive.notes.indices { if let age = ages[archive.notes[index].title] {
            archive.notes[index].updatedAt = min(day(-age).addingTimeInterval(9.5 * 3600), Clock.now())
        } }
        let studio = Folder("Studio")
        archive.notes += [
            Note(title: "Photography brief", body: "Natural light, plain backgrounds, and one close view of each paper.", folder: studio, updatedAt: day(-6)),
            Note(title: "Paper stock comparison", body: "The cotton sheet holds colour best. The recycled one ships sooner.", updatedAt: day(-16)),
            Note(title: "Returns policy questions", body: "Who pays for the return label when an order arrives damaged?", folder: Folder("Operations"), updatedAt: day(-22))
        ]
        archive.folders = (archive.folders ?? []) + [Folder("Operations")]
        archive.trash = [
            Note(title: "Old mailing draft", body: "The first version of the spring announcement.", folder: studio, deletedAt: day(-1)),
            Note(title: "Venue options", body: "Three rooms near the station, all free in March.", deletedAt: day(-6)),
            Note(title: "Call with the framer", body: "Quoted per metre. Ask again in autumn.", folder: Folder("Operations"), deletedAt: day(-10))
        ]
        store.replaceAll(with: archive)
    }
}
