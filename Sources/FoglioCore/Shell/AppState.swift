import SwiftUI
import Observation

enum Section: String, CaseIterable, Identifiable {
    case today, tasks, notes, calendar, settings
    #if FOGLIO_DEV
    case inbox
    #endif

    var id: String { rawValue }

    var label: String {
        switch self {
        case .today: "Today"
        case .notes: "Notes"
        case .tasks: "Tasks"
        case .calendar: "Calendar"
        case .settings: "Settings"
        #if FOGLIO_DEV
        case .inbox: "Inbox"
        #endif
        }
    }

    var icon: Glyph {
        switch self {
        case .today: .sun
        case .notes: .fileText
        case .tasks: .listTodo
        case .calendar: .calendar
        case .settings: .settings
        #if FOGLIO_DEV
        case .inbox: .inbox
        #endif
        }
    }

    static let primaryItems: [Section] = [.today, .tasks, .notes, .calendar]

    /// Teams have no calendar.
    static func primaryItems(teamActive: Bool) -> [Section] {
        primaryItems.filter { $0 != .calendar || !teamActive }
    }
}

struct TaskPresentation: Identifiable {
    let task: TaskItem
    let isNew: Bool
    var id: UUID { task.id }
}

@Observable
final class AppState {
    /// Going to a page closes search, however the page was opened.
    var section: Section = .today {
        didSet {
            if searching { searching = false }
            if showingDeletedNotes {
                showingDeletedNotes = false
            }
            if showingDeletedTasks { showingDeletedTasks = false }
        }
    }
    var showingDeletedNotes = false {
        didSet {
            search = ""
            endNoteSelection()
        }
    }
    /// Only a team keeps deleted tasks.
    var showingDeletedTasks = false { didSet { search = "" } }
    var search: String = ""

    /// Project shown in Tasks, chosen in the sidebar or the task filters.
    var taskProject: String?

    /// The task editor, opened from any page. Only one is open at a time, so
    /// nothing can replace a draft that is still being written.
    private(set) var taskEdit: TaskPresentation? { didSet { taskDraftChanged = false } }
    /// Whether the open editor has unsaved changes.
    @ObservationIgnored var taskDraftChanged = false
    /// Bumped to ask the editor to close. It confirms first when there are changes.
    private(set) var taskCloseRequests = 0
    /// A task picked on the page while another is open in the side panel, and a
    /// count bumped with it. The editor moves to it once its draft is saved or
    /// discarded.
    private(set) var taskSwitch: TaskItem?
    private(set) var taskSwitchRequests = 0
    /// Kept until dismissed so a deletion can be undone from any page.
    var deletedTask: TaskItem?

    /// Beside the side panel the page stays usable, so a task picked there
    /// replaces the open one. A dialog covers the page, so nothing else opens.
    func openTask(_ task: TaskItem) {
        guard let open = taskEdit else {
            taskEdit = TaskPresentation(task: task, isNew: false)
            return
        }
        guard taskPlacement == .drawer, open.id != task.id else { return }
        taskSwitch = task
        taskSwitchRequests += 1
    }
    /// Replaces the open task with a related one, in the same editor.
    func showRelatedTask(_ task: TaskItem) {
        guard taskEdit != nil else { return }
        taskEdit = TaskPresentation(task: task, isNew: false)
    }
    func requestTaskClose() { taskCloseRequests += 1 }
    func closeTask() { taskEdit = nil }

    @MainActor
    func createTask(in store: Store, status: TaskBoardStatus? = nil, lane: Lane? = nil, priority: TaskPriority? = nil,
                    type: TaskType? = nil, cycle: UUID? = nil, quick: QuickTask? = nil) {
        guard taskEdit == nil, let status = status ?? store.statuses.first(where: { $0.id == "todo" }) ?? store.statuses.first else { return }
        var task = TaskItem(label: quick?.title ?? "", lane: lane ?? store.defaultLane, done: status.category.isClosed,
                            workflow: status.category, statusID: status.id,
                            priority: quick?.priority ?? priority, project: section == .tasks ? taskProject : nil,
                            dueDate: quick?.dueDate, type: type)
        task.cycleID = cycle
        taskEdit = TaskPresentation(task: task, isNew: true)
    }

    @MainActor
    func deleteTask(_ task: TaskItem, in store: Store) {
        let deleted = store.tasks.first { $0.id == task.id } ?? task
        store.deleteTask(id: task.id)
        forgetDeletedTask(in: store)
        deletedTask = deleted
    }

    /// Undo needs a deleted task's files, so they go when it is no longer offered.
    @MainActor
    func forgetDeletedTask(in store: Store) {
        store.removeUnusedAttachments(deletedTask?.attachments ?? [])
        deletedTask = nil
    }

    // Notes UI state, mirroring the design's `folder` / `activeNote` /
    // `activeBlock` (Day Log.dc.html:644). `folderFilter == nil` is "All notes".
    var folderFilter: Folder?
    var activeNoteId: UUID?
    var activeBlock: Int?

    /// Optional Markdown editing, available from the note's options menu.
    /// The default editor is a continuous document in either mode.
    var sourceMode = false { didSet { defaults.set(sourceMode, forKey: "sourceMode") } }

    /// Notes ticked in the list, and whether the list is showing its
    /// checkboxes at all.
    ///
    /// Here rather than in `NotesView` so Escape can back out of a selection
    /// from the window's cancel chain, the same way it backs out of a search.
    var selectingNotes = false
    var noteSelection: Set<UUID> = []

    /// Ends a selection too, since it could hold notes that are no longer in view.
    func showFolder(_ folder: Folder?) {
        if showingDeletedNotes { showingDeletedNotes = false }
        folderFilter = folder
        endNoteSelection()
    }

    /// Leaves selection mode, dropping whatever was ticked.
    func endNoteSelection() {
        selectingNotes = false
        noteSelection = []
    }

    /// Entry points outside Notes must reveal the requested note even when
    /// the previous Notes visit left a different folder or search selected.
    func openNote(_ note: Note, startWriting: Bool = false) {
        search = ""
        folderFilter = note.folder
        activeNoteId = note.id
        activeBlock = startWriting ? 0 : nil
        endNoteSelection()
        section = .notes
    }

    /// Keep using the same quick note across renames and folder moves.
    private var quickNoteKey = "quickNoteId"
    var quickNoteId: UUID = UUID() {
        didSet { defaults.set(quickNoteId.uuidString, forKey: quickNoteKey) }
    }

    func resetForWorkspace(teamID: UUID?) {
        search = ""
        showingDeletedTasks = false
        taskProject = nil
        folderFilter = nil
        activeNoteId = nil
        activeBlock = nil
        endNoteSelection()
        quickNoteKey = teamID.map { "quickNoteId.\($0)" } ?? "quickNoteId"
        quickNoteId = defaults.string(forKey: quickNoteKey).flatMap(UUID.init(uuidString:)) ?? UUID()
        taskEdit = nil
        deletedTask = nil
        searching = false
        if section != .tasks { section = .today }
    }

    @MainActor
    func openQuickNote(in store: Store) {
        // A deleted quick note must remain recoverable with its own identity.
        if store.trash.contains(where: { $0.id == quickNoteId }) { quickNoteId = UUID() }
        openNote(store.quickNote(id: quickNoteId), startWriting: true)
    }

    var taskLayout: TaskLayout = .board {
        didSet { defaults.set(taskLayout.rawValue, forKey: "taskLayout") }
    }

    var taskGrouping: TaskGrouping = .none {
        didSet { defaults.set(taskGrouping.rawValue, forKey: "taskGrouping") }
    }

    var calendarScope: CalendarScope = .week {
        didSet { defaults.set(calendarScope.rawValue, forKey: "calendarScope") }
    }

    /// Off until chosen, because the note list has its own folder filter.
    var noteFoldersVisible = false { didSet { defaults.set(noteFoldersVisible, forKey: "noteFoldersVisible") } }

    var taskPlacement: TaskPlacement = .drawer {
        didSet { defaults.set(taskPlacement.rawValue, forKey: "taskPlacement") }
    }

    var closeTaskOnOutsideClick: Bool = true {
        didSet { defaults.set(closeTaskOnOutsideClick, forKey: "closeTaskOnOutsideClick") }
    }

    var sidebarVisible = true { didSet { defaults.set(sidebarVisible, forKey: "sidebarVisible") } }
    /// The width last chosen by dragging, used when the window opens.
    var sidebarWidth: CGFloat = AppState.sidebarWidths.ideal {
        didSet { if sidebarWidth != oldValue { defaults.set(Double(sidebarWidth), forKey: "sidebarWidth") } }
    }
    static let sidebarWidths: (min: CGFloat, ideal: CGFloat, max: CGFloat) = (212, 252, 380)

    /// The width of the task and meeting side panels, chosen by dragging their edge.
    var sidePanelWidth: CGFloat = AppState.sidePanelWidths.ideal {
        didSet { if sidePanelWidth != oldValue { defaults.set(Double(sidePanelWidth), forKey: "sidePanelWidth") } }
    }
    static let sidePanelWidths: (min: CGFloat, ideal: CGFloat, max: CGFloat) = (380, 460, 1100)
    static func clampedSidePanelWidth(_ width: CGFloat) -> CGFloat {
        min(max(width.rounded(), sidePanelWidths.min), sidePanelWidths.max)
    }

    /// The search palette (⌘K).
    var searching = false

    /// Bumped to ask the window to put the caret in the page's filter field (⌘F).
    var searchFocusRequests = 0

    var themeMode: ThemeMode = .dark { didSet { saveTheme() } }
    var accent: AccentColor = .blue { didSet { saveTheme() } }
    /// Saved together, because a theme without an accent is read as an older preference.
    private func saveTheme() {
        defaults.set(themeMode.rawValue, forKey: "theme")
        defaults.set(accent.rawValue, forKey: "accent")
    }
    /// Fonts, sizes and spacing. Every view reads them through `Theme`.
    var appearance = Appearance() {
        didSet {
            guard appearance != oldValue else { return }
            Appearance.current = appearance
            if let data = try? JSONEncoder().encode(appearance) { defaults.set(data, forKey: "appearance") }
        }
    }
    var agentConnectorEnabled = false { didSet { defaults.set(agentConnectorEnabled, forKey: "agentConnectorEnabled") } }
    var agentConnectorAllowEdits = false { didSet { defaults.set(agentConnectorAllowEdits, forKey: "agentConnectorAllowEdits") } }
    var agentConnectorStatus = AgentConnectorStatus.off
    /// A Settings page to show, taken by Settings when it opens or is already open.
    var requestedSettingsPane: SettingsPane?

    private(set) var newNoteShortcut = HotKeyCenter.Shortcut.newNote
    var newNoteShortcutError: String?
    @ObservationIgnored var installNewNoteShortcut: ((HotKeyCenter.Shortcut) throws -> Void)?

    /// Validate and register before saving; failed registration preserves the old preference.
    @discardableResult
    func setNewNoteShortcut(_ shortcut: HotKeyCenter.Shortcut) -> Bool {
        if let error = shortcut.validationError {
            newNoteShortcutError = error
            return false
        }
        do {
            let data = try JSONEncoder().encode(shortcut)
            try installNewNoteShortcut?(shortcut)
            defaults.set(data, forKey: "newNoteShortcut")
            newNoteShortcut = shortcut
            newNoteShortcutError = nil
            return true
        } catch {
            newNoteShortcutError = error.localizedDescription
            return false
        }
    }

    var theme: Theme { theme(for: themeMode) }

    /// Views read the theme for every color, so each customized one is built once.
    func theme(for mode: ThemeMode, accent other: AccentColor? = nil) -> Theme {
        let look = appearance, key = ThemeKey(mode: mode, accent: other ?? accent)
        if themesLook != look { themes = [:]; themesLook = look }
        if let theme = themes[key] { return theme }
        let theme = look.applied(to: mode, accent: key.accent)
        themes[key] = theme
        return theme
    }
    private struct ThemeKey: Hashable { let mode: ThemeMode, accent: AccentColor }
    @ObservationIgnored private var themes: [ThemeKey: Theme] = [:]
    @ObservationIgnored private var themesLook = Appearance()

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: "newNoteShortcut"),
           let shortcut = try? JSONDecoder().decode(HotKeyCenter.Shortcut.self, from: data),
           shortcut.validationError == nil {
            newNoteShortcut = shortcut
        }
        appearance = defaults.data(forKey: "appearance").flatMap { try? JSONDecoder().decode(Appearance.self, from: $0) } ?? Appearance()
        Appearance.current = appearance
        agentConnectorEnabled = defaults.bool(forKey: "agentConnectorEnabled")
        agentConnectorAllowEdits = defaults.bool(forKey: "agentConnectorAllowEdits")
        if defaults.object(forKey: "sidebarVisible") != nil { sidebarVisible = defaults.bool(forKey: "sidebarVisible") }
        if defaults.object(forKey: "sidebarWidth") != nil {
            sidebarWidth = min(max(CGFloat(defaults.double(forKey: "sidebarWidth")), Self.sidebarWidths.min), Self.sidebarWidths.max)
        }
        if defaults.object(forKey: "sidePanelWidth") != nil {
            sidePanelWidth = Self.clampedSidePanelWidth(CGFloat(defaults.double(forKey: "sidePanelWidth")))
        }
        if defaults.object(forKey: "noteFoldersVisible") != nil { noteFoldersVisible = defaults.bool(forKey: "noteFoldersVisible") }
        taskLayout = TaskLayout(rawValue: defaults.string(forKey: "taskLayout") ?? "") ?? .board
        taskGrouping = TaskGrouping(rawValue: defaults.string(forKey: "taskGrouping") ?? "") ?? .none
        calendarScope = CalendarScope(rawValue: defaults.string(forKey: "calendarScope") ?? "") ?? .week
        taskPlacement = TaskPlacement(rawValue: defaults.string(forKey: "taskPlacement") ?? "") ?? .drawer
        if defaults.object(forKey: "closeTaskOnOutsideClick") != nil {
            closeTaskOnOutsideClick = defaults.bool(forKey: "closeTaskOnOutsideClick")
        }
        if let saved = ThemeMode.restore(theme: defaults.string(forKey: "theme"), accent: defaults.string(forKey: "accent")) {
            themeMode = saved.theme; accent = saved.accent
        }
        if defaults.object(forKey: "sourceMode") != nil {
            sourceMode = defaults.bool(forKey: "sourceMode")
        }
        if let raw = defaults.string(forKey: "quickNoteId"), let id = UUID(uuidString: raw) {
            quickNoteId = id
        } else {
            defaults.set(quickNoteId.uuidString, forKey: quickNoteKey)
        }
    }
}
