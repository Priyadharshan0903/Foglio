import AppKit
import SwiftUI

/// Entry point, called from the thin `Foglio` executable target.
///
/// Everything lives in this library rather than the executable so the test
/// target can link it without dragging in `@main` — linking an executable into
/// a test host starts the AppKit run loop and hangs the test runner.
public func runFoglio() -> Never {
    // Top-level code in the executable already runs on the main thread; this
    // just tells the compiler so.
    MainActor.assumeIsolated {
        let app = NSApplication.shared
        app.delegate = AppDelegate.shared // NSApplication.delegate is weak
        app.setActivationPolicy(.regular)
        app.run()
    }
    exit(0)
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    static let shared = AppDelegate()

    private let state = AppState()
    private let personal = Store()
    #if FOGLIO_DEV
    private lazy var workspaces = {
        var api = LocalWorkspaceAPI(), signIn = ExampleSignIn.ifRequested
        if signIn == nil, let settings = SignInSettings.bundled {
            let service = WebSignIn(settings: settings)
            signIn = SignIn(service: service)
            api = LocalWorkspaceAPI(server: settings.server) { try await service.accessToken() }
        }
        return WorkspaceSession(state: state, personal: personal, defaults: .standard, api: api, signIn: signIn)
    }()
    private var store: Store { workspaces.store }
    private var canCapture: Bool { workspaces.canCapture }
    #else
    private var store: Store { personal }
    private var canCapture: Bool { true }
    #endif
    private let calendar = CalendarSource()
    private var window: NSWindow?
    private var calendarTimer: Timer?
    private var agentConnector: AgentConnectorController?
    private var newNoteHotKeyID: UInt32?

    /// Observers for the trash sweep — see `startTrashSweep()`.
    private var sweepObservers: [NSObjectProtocol] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        Debug.log("didFinishLaunching")
        Typo.registerBundledFonts()
        Debug.log("fonts: bundled=\(Typo.bundledAvailable) sample=\(Typo.describeResolved())")
        personal.load()
        agentConnector = AgentConnectorController(state: state, store: personal, calendar: calendar)
        agentConnector?.applySettings()
        observeAgentSettings()
        calendar.refreshAccess()
        calendar.resumeWatching()
        startCalendarRefresh()
        startTrashSweep()

        installMenu()
        registerHotKeys()
        showMainWindow()
    }

    private func observeAgentSettings() {
        withObservationTracking {
            _ = state.agentConnectorEnabled
            _ = state.agentConnectorAllowEdits
        } onChange: { [weak self] in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.agentConnector?.applySettings()
                    self?.observeAgentSettings()
                }
            }
        }
    }

    private func installMenu() {
        MainMenu.install(
            onQuickCapture: { [weak self] in self?.openQuickNote() },
            onNewNote: { [weak self] in self?.newScratchNote() },
            onTasks: { [weak self] in self?.go(.tasks) },
            onFind: { [weak self] in
                guard let self else { return }
                if let editor = NoteTextView.editing(in: NSApp.keyWindow) { return editor.showFind() }
                self.showMainWindow()
                guard self.pageAvailable else { return }
                guard [.notes, .tasks].contains(self.state.section) else { self.openSearch(); return }
                self.state.searching = false
                self.state.searchFocusRequests += 1
            },
            onSearch: { [weak self] in self?.openSearch() },
            onSection: { [weak self] index in
                guard let self, self.pageAvailable else { return }
                let sections = Section.primaryItems(teamActive: self.store !== self.personal)
                guard sections.indices.contains(index) else { return }
                self.state.taskProject = nil
                self.go(sections[index])
            },
            onToggleSidebar: { [weak self] in Motion.perform { self?.state.sidebarVisible.toggle() } },
            onSettings: { [weak self] in self?.go(.settings) },
            onToggleSource: { [weak self] in
                guard let self else { return }
                self.showMainWindow()
                guard self.pageAvailable else { return }
                self.state.section = .notes
                self.state.sourceMode.toggle()
            }
        )
    }

    private func registerHotKeys() {
        HotKeyCenter.shared.register(.quickCapture) { [weak self] in self?.openQuickNote() }
        HotKeyCenter.shared.register(.tasks) { [weak self] in self?.go(.tasks) }
        state.installNewNoteShortcut = { [weak self] shortcut in
            guard let self else { return }
            self.newNoteHotKeyID = try HotKeyCenter.shared.replace(self.newNoteHotKeyID, with: shortcut) { [weak self] in
                self?.newScratchNote()
            }
        }
        do { try state.installNewNoteShortcut?(state.newNoteShortcut) }
        catch { state.newNoteShortcutError = error.localizedDescription }
    }

    private var pageAvailable: Bool { canCapture && state.taskEdit == nil }

    private func openSearch() {
        showMainWindow()
        guard pageAvailable, window?.attachedSheet == nil else { return }
        state.searching.toggle()
    }

    /// Bring the window forward on a given section.
    private func go(_ section: Section) {
        // An open task stays in front until it is saved or closed.
        guard state.taskEdit == nil else { showMainWindow(); return }
        if state.section != section { state.search = "" }
        state.section = section
        showMainWindow()
    }

    private func openQuickNote() {
        guard pageAvailable else { showMainWindow(); return }
        state.openQuickNote(in: store)
        showMainWindow()
    }

    /// New note from the menu or the user-configurable global shortcut.
    private func newScratchNote() {
        guard pageAvailable else { showMainWindow(); return }
        let note = store.newNote(in: state.folderFilter ?? .scratch)
        state.search = ""
        state.section = .notes
        state.endNoteSelection()
        state.activeNoteId = note.id
        state.activeBlock = 0
        showMainWindow()
    }

    // Clicking Foglio in the Dock after closing or minimizing restores this window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag || window?.isMiniaturized == true { showMainWindow() }
        return true
    }

    /// Purges trashed notes past their ten days, once at launch — `store.load()`
    /// already did that one — and then whenever the calendar day rolls over or
    /// the app comes back to the front.
    ///
    /// Three triggers rather than a timer aimed at midnight:
    ///
    /// - `NSCalendarDayChanged` fires when the system's day rolls over, which
    ///   covers the app being up and awake at 00:00. A hand-rolled timer
    ///   wouldn't: it doesn't fire while the Mac is asleep, and "next
    ///   midnight" isn't `+86400` — DST and timezone changes move it.
    /// - `didBecomeActive` covers the day having rolled over while the Mac was
    ///   asleep or the app was in the background, so the sweep happens the
    ///   moment you come back to it.
    /// - Launch covers the app having been closed at midnight entirely.
    ///
    /// No "already swept today" bookkeeping, because there is nothing to
    /// protect against: expiry always lands on a midnight boundary, so a sweep
    /// that runs hourly deletes exactly the files a sweep that runs daily
    /// would, at the same observable moments. It touches the disk only when
    /// something has actually expired.
    private func startTrashSweep() {
        let center = NotificationCenter.default
        for name in [NSNotification.Name.NSCalendarDayChanged, NSApplication.didBecomeActiveNotification] {
            sweepObservers.append(
                center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        if self.store !== self.personal { self.personal.purgeExpiredTrash() }
                        let purged = self.store.purgeExpiredTrash()
                        if purged > 0 { Debug.log("trash: purged \(purged) expired note(s)") }
                    }
                }
            )
        }
    }

    /// Quitting must not drop a task that is still being written.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard state.taskDraftChanged else { return .terminateNow }
        showMainWindow()
        state.requestTaskClose()
        return .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        agentConnector?.stop()
        if store !== personal { personal.flushPendingSaves() }
        store.flushPendingSaves()
    }

    /// Meetings move during the day, so re-read every 15 minutes. Cheap for a
    /// local file; a single conditional GET for a subscription URL.
    private func startCalendarRefresh() {
        calendarTimer = Timer.scheduledTimer(withTimeInterval: 900, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                Task { await self.calendar.reload() }
            }
        }
    }

    /// Closing the window closes an open task first.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard state.taskEdit != nil else { return true }
        state.requestTaskClose()
        return false
    }

    func windowWillClose(_ notification: Notification) {
        if store !== personal { personal.flushPendingSaves() }
        store.flushPendingSaves()
    }

    private func showMainWindow() {
        if let window {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let w = MainWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 900),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        w.title = "Foglio"
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isReleasedWhenClosed = false
        w.minSize = NSSize(width: 900, height: 700)
        #if FOGLIO_DEV
        w.title = "Foglio Dev"
        w.contentView = NSHostingView(rootView: WorkspaceWindow(session: workspaces, calendar: calendar))
        #else
        w.contentView = NSHostingView(rootView: MainWindowView(state: state, store: store, calendar: calendar))
        #endif
        w.center()

        w.delegate = self
        // Escape backs out of the narrowest thing first — a note selection,
        // then a search — and only closes the window when there's nothing left
        // to back out of.
        w.onCancel = { [weak self] in
            guard let self else { return false }
            if self.state.searching {
                self.state.searching = false
                return true
            }
            if self.state.taskEdit != nil {
                self.state.requestTaskClose()
                return true
            }
            if self.state.selectingNotes {
                self.state.endNoteSelection()
                return true
            }
            if !self.state.search.isEmpty {
                self.state.search = ""
                return true
            }
            if self.state.showingDeletedNotes {
                self.state.showingDeletedNotes = false
                return true
            }
            if self.state.showingDeletedTasks {
                self.state.showingDeletedTasks = false
                return true
            }
            return false
        }

        window = w
        w.makeKeyAndOrderFront(nil)
        // Open with nothing focused, so shortcuts work before the first click.
        w.makeFirstResponder(nil)
        NSApp.activate(ignoringOtherApps: true)
        Debug.log("showMainWindow: frame=\(w.frame) visible=\(w.isVisible)")
    }
}
