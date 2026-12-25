import AppKit
import SwiftUI
@testable import FoglioCore

/// Opt-in layout checks; all data and preferences are isolated from the app.
@MainActor
func renderSettingsPreviewsIfRequested() {
    guard let path = ProcessInfo.processInfo.environment["FOGLIO_SETTINGS_PREVIEWS"] else { return }
    Typo.registerBundledFonts()
    let output = URL(fileURLWithPath: path)
    try! FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("foglio-settings-preview-\(UUID())")
    let suite = "FoglioSettingsPreview-\(UUID())"
    let defaults = UserDefaults(suiteName: suite)!
    defer { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
    let store = Store(root: root); store.load()
    let state = AppState(defaults: defaults); state.section = .settings
    state.agentConnectorStatus = .connected(allowEdits: false)
    state.agentConnectorEnabled = true
    let calendar = CalendarSource(defaults: defaults, cacheRoot: root.appendingPathComponent("calendar"))
    func render<Content: View>(_ name: String, width: CGFloat = 1200, height: CGFloat = 860, content: Content) {
        let host = NSHostingView(rootView: content)
        let window = ActiveWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.15)); host.layoutSubtreeIfNeeded()
        if ProcessInfo.processInfo.environment["FOGLIO_PAGE_PREVIEW_LIVE"] != nil, let image = liveImage(of: window) {
            try! NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(name + ".png"))
        } else if let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try! bitmap.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(name + ".png"))
        }
        window.close()
    }
    #if FOGLIO_DEV
    // The checks have no icon of their own, and Welcome shows the app's.
    if let icon = NSImage(contentsOfFile: "build/Foglio.icns") { NSApplication.shared.applicationIconImage = icon }
    let api = FixtureWorkspaceAPI()
    let session = WorkspaceSession(state: state, personal: store, defaults: defaults, api: api)
    for mode in [ThemeMode.dark, .light] {
        state.themeMode = mode
        render("welcome-" + mode.rawValue, width: 900, height: 700,
               content: WorkspaceWelcome(session: session).environment(\.theme, state.theme))
        for action in [OrganizationForm.Mode.create, .join] {
            render(action.title + "-" + mode.rawValue, width: 900, height: 700,
                   content: WorkspaceWelcome(session: session, form: action).environment(\.theme, state.theme)
                    .preferredColorScheme(state.theme.isDark ? .dark : .light))
        }
        session.message = "The team server is not running."
        render("welcome-offline-" + mode.rawValue, width: 900, height: 700,
               content: WorkspaceWelcome(session: session).environment(\.theme, state.theme))
        session.message = nil
    }
    Task { await session.perform(.list, selecting: api.first.id) }
    let deadline = Date().addingTimeInterval(2)
    while session.activeTeam == nil && Date() < deadline {
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
    }
    precondition(session.activeTeam == api.first)
    for mode in [ThemeMode.dark, .light] {
        state.themeMode = mode
        session.manageOrganizations()
        render("memberships-" + mode.rawValue, width: 900, height: 700,
               content: MainWindowView(state: state, store: session.store, calendar: calendar).environment(session))
        state.section = .notes
        render("team-" + mode.rawValue, width: 900, height: 700,
               content: MainWindowView(state: state, store: session.store, calendar: calendar).environment(session))
    }
    session.usePersonal()
    state.section = .settings
    #endif
    for mode in ThemeMode.allCases {
        state.themeMode = mode
        render("appearance-" + mode.rawValue, content: SettingsView(state: state, store: store))
    }
    var panes = SettingsPane.allCases
    #if FOGLIO_DEV
    panes.removeAll { $0 == .organizations }
    #endif
    for mode in [ThemeMode.dark, .light] {
        state.themeMode = mode
        for pane in panes.filter({ $0 != .appearance }) {
            render(pane.rawValue + "-" + mode.rawValue, content: SettingsView(state: state, store: store, initialPane: pane))
        }
    }
    state.themeMode = .dark
    for pane in panes {
        render(pane.rawValue + "-compact", width: 700, height: 740,
               content: SettingsView(state: state, store: store, initialPane: pane))
    }
    render("settings-window", width: 1600, height: 940, content: MainWindowView(state: state, store: store, calendar: calendar))
    print("Settings previews saved to \(path)")
}
