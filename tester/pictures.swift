import AppKit
import SwiftUI
@testable import FoglioCore

// The tester puts this in place of the start of the app's own tests, in a copy of the app.
// It signs in as one person on the test server, takes pictures of the team's pages, and
// writes down what the app holds. Its library and settings are temporary.

@MainActor
func stop(_ problem: String) -> Never {
    FileHandle.standardError.write(Data((problem + "\n").utf8))
    exit(1)
}

@MainActor
func wait(_ seconds: Double, for work: @escaping @MainActor () async -> Void) {
    var done = false
    Task { await work(); done = true }
    let deadline = Date().addingTimeInterval(seconds)
    while !done, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    if !done { stop("The app did not finish within \(Int(seconds)) seconds.") }
}

@MainActor
func scrollToEnd(_ view: NSView) {
    if let scroll = view as? NSScrollView, let document = scroll.documentView {
        let clip = scroll.contentView
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: max(clip.bounds.minY, document.frame.height - clip.bounds.height + clip.contentInsets.bottom)))
        scroll.reflectScrolledClipView(clip)
    }
    view.subviews.forEach(scrollToEnd)
}

@MainActor
func takePictures() {
    let environment = ProcessInfo.processInfo.environment
    guard let port = environment["TESTER_PORT"].flatMap(UInt16.init), let key = environment["TESTER_KEY"],
          let team = environment["TESTER_TEAM"].flatMap(UUID.init(uuidString:)), let path = environment["TESTER_OUTPUT"] else {
        stop("This is started by tester/tester pictures.")
    }
    _ = NSApplication.shared
    Typo.registerBundledFonts()
    let output = URL(fileURLWithPath: path)
    let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("foglio-tester-\(UUID())")
    let suite = "FoglioTester-\(UUID())"
    let defaults = UserDefaults(suiteName: suite)!
    defer { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
    let personal = Store(root: root)
    personal.load()
    let state = AppState(defaults: defaults)
    let calendar = CalendarSource(defaults: defaults, cacheRoot: root.appendingPathComponent("calendar"))
    let session = WorkspaceSession(state: state, personal: personal, defaults: defaults,
                                   api: LocalWorkspaceAPI(testPort: port, credential: key))
    wait(20) { await session.perform(.list, selecting: team); await session.syncTasks() }
    guard session.activeTeam?.id == team else { stop("The app could not open the team. \(session.message ?? "")") }
    if let problem = session.syncProblem { stop("The app could not sync. \(problem)") }
    let store = session.store

    let known = Set(store.tasks.map(\.id))
    let held: [[String: Any]] = store.tasks.map { task in
        TeamTaskFields(task, rank: "", in: store, known: known).changes(from: nil).merging(["id": task.id.uuidString, "ticket": task.ticketID]) { $1 }
    }
    try! JSONSerialization.data(withJSONObject: held).write(to: output.appendingPathComponent("app.json"))

    func picture(_ name: String, width: CGFloat = 1440, height: CGFloat = 860, atEnd: Bool = false, of view: AnyView? = nil) {
        let host = NSHostingView(rootView: view ?? AnyView(MainWindowView(state: state, store: store, calendar: calendar).environment(session)))
        let window = ActiveWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        if atEnd {
            // Showing the window can shrink it to fit the screen, which moves the end.
            _ = liveImage(of: window)
            scrollToEnd(host)
            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        }
        guard let image = liveImage(of: window) else { stop("macOS did not give a picture of the window.") }
        try! NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(name + ".png"))
        window.close()
    }

    state.section = .tasks
    for mode in [ThemeMode.light, .dark] {
        state.themeMode = mode
        picture("board-\(mode.rawValue)")
    }
    state.themeMode = .light
    picture("board-narrow", width: 900, height: 700)
    for (name, layout) in [("list", TaskLayout.list), ("timeline", .timeline)] {
        state.taskLayout = layout
        picture(name)
    }
    state.taskLayout = .board
    let stories = store.tasks.filter { story in store.tasks.contains { $0.parentID == story.id } }
    let asked = environment["TESTER_TICKETS"]?.split(separator: ",").map(String.init) ?? stories.prefix(2).map(\.ticketID)
    for ticket in asked {
        guard let task = store.tasks.first(where: { $0.ticketID == ticket }) else { stop("The app has no \(ticket).") }
        state.openTask(task)
        picture("task-\(ticket)", height: 1100)
        picture("task-\(ticket)-end", height: 1100, atEnd: true)
        state.closeTask()
    }
    state.section = .today
    picture("today")
    session.manageOrganizations()
    picture("organizations")
    if let organization = session.activeOrganization {
        wait(20) { _ = await session.loadMembers(of: organization.id) }
        picture("members", width: 780, height: 560, of: AnyView(ScrollView {
            OrganizationMembers(session: session, organization: organization) {}.frame(maxWidth: 720).padding(24)
        }.background(state.theme.page).environment(\.theme, state.theme).preferredColorScheme(.light)))
    }
}

MainActor.assumeIsolated { takePictures() }
exit(0)
