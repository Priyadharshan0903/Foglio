import Foundation
import Observation
import FoglioConnectorKit

/// The whole data layer.
///
/// Everything lives in memory and is written through to disk under
/// Application Support:
///
///     Foglio/
///       notes/<slug>-<id8>.md    one markdown file per note
///       trash/<slug>-<id8>.md    trashed notes, awaiting the ten-day purge
///       folders.json
///       lanes.json
///       tasks.json
///
/// Notes are the format users are meant to see; the three JSON files are small
/// enough that rewriting one on change costs nothing at this scale.
@Observable
@MainActor
final class Store {
    private(set) var notes: [Note] = []
    /// Notes moved to the trash, newest first.
    ///
    /// A separate list rather than a flag on `notes`, so that nothing which
    /// reads `notes` — search, the folder counts, pin targets, wiki-links,
    /// the export — has to learn about the trash to keep trashed notes out.
    private(set) var trash: [Note] = []
    /// Every folder the sidebar offers, in the order it shows them.
    ///
    /// Kept as its own list rather than derived from the notes, because a
    /// folder you have just made — and one you have emptied — has no notes to
    /// derive it from, and should still be there.
    private(set) var folders: [Folder] = []
    /// Every lane the task board shows, in the order it shows them.
    ///
    /// Its own list for the same reason `folders` is: a lane you have just
    /// made — and one you have emptied — has no tasks to be derived from, and
    /// the *order* of the columns exists nowhere else at all.
    private(set) var lanes: [Lane] = []
    private(set) var tasks: [TaskItem] = []
    private(set) var taskWorkspace = TaskWorkspace()
    var statuses: [TaskBoardStatus] { taskWorkspace.statuses }
    /// A team's statuses belong to its server.
    var canEditStatuses: Bool { teamKey == nil }
    var manuallyOrderedTasks: [TaskItem] {
        guard let order = taskWorkspace.taskOrder else { return TaskSort.newest.ordered(tasks) }
        let byID = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0) })
        var seen = Set<UUID>()
        let known = order.compactMap { id -> TaskItem? in
            guard seen.insert(id).inserted else { return nil }
            return byID[id]
        }
        // Newly imported or externally added tasks remain reachable at the top.
        return TaskSort.newest.ordered(tasks.filter { !seen.contains($0.id) }) + known
    }

    /// Unused in Personal, which never sends anything.
    private(set) var teamNotes = TeamNoteMarks()

    /// Set by team sync, and empty in Personal.
    var pullRequests: [UUID: [TaskPullRequest]] = [:]
    /// Set by team sync, and empty in Personal.
    var taskDetails: [UUID: TeamTaskDetails] = [:]
    /// Set by team sync, and empty in Personal. Includes people who left.
    var people: [TeamPerson] = []
    /// Set by team sync, and empty in Personal.
    var plan = TeamPlan()
    var choosesPeople: Bool { teamKey != nil }

    let root: URL
    private let teamKey: String?
    var isTeam: Bool { teamKey != nil }
    @ObservationIgnored private(set) var persistenceError: String?
    @ObservationIgnored var editingTaskIds: Set<UUID> = []
    /// Called after a task or its order changes, but not for changes that sync applies.
    @ObservationIgnored var onTaskChange: (() -> Void)?
    /// The same, for notes.
    @ObservationIgnored var onNoteChange: (() -> Void)?
    @ObservationIgnored private var editingNoteFields: [UUID: Set<NoteField>] = [:]
    /// Notes with the cursor in them.
    var editingNoteIds: Set<UUID> { Set(editingNoteFields.keys) }
    func clearPersistenceError() { persistenceError = nil }
    private var loaded = false

    /// The filename each note currently occupies on disk.
    ///
    /// Filenames are derived from the title, so they change as you rename a
    /// note. Without remembering the previous name, every save wrote a *new*
    /// file and orphaned the last one — typing an 11-character title left 11
    /// files behind, which then reloaded as 11 duplicate notes.
    private var fileNames: [UUID: String] = [:]

    /// The same, for the files under `trash/`.
    private var trashFileNames: [UUID: String] = [:]

    /// Pending debounced disk writes, keyed by note.
    private var pendingSaves: [UUID: Task<Void, Never>] = [:]
    /// Notes whose latest text could not be written, so it is only in memory.
    @ObservationIgnored private var unwritten: Set<UUID> = []

    init(root: URL? = nil, teamKey: String? = nil) {
        self.teamKey = teamKey
        self.root = root ?? Store.defaultRoot()
    }

    static func defaultRoot() -> URL {
        FoglioPaths.library
    }

    private var notesDir: URL { root.appendingPathComponent("notes", isDirectory: true) }
    private var trashDir: URL { root.appendingPathComponent("trash", isDirectory: true) }
    private var teamNotesURL: URL { root.appendingPathComponent("team-notes.json") }
    private var foldersURL: URL { root.appendingPathComponent("folders.json") }
    private var lanesURL: URL { root.appendingPathComponent("lanes.json") }
    private var workspaceURL: URL { root.appendingPathComponent("task-workspace.json") }
    private var tasksURL: URL { root.appendingPathComponent("tasks.json") }
    // Legacy files only mark an existing library. Never load or overwrite them.
    private var logURL: URL { root.appendingPathComponent("log.json") }
    private var milestonesURL: URL { root.appendingPathComponent("milestones.json") }

    // MARK: - Loading

    func load() {
        guard !loaded else { return }
        loaded = true

        try? FileManager.default.createDirectory(at: notesDir, withIntermediateDirectories: true)

        notes = loadNotes()
        trash = loadTrash()
        if isTeam { loadTeamNotes() }

        // Only a genuinely new directory receives the welcome note. Emptying
        // a library or importing an empty archive must stay empty on relaunch.
        let isNewStore = notes.isEmpty && trash.isEmpty && ![foldersURL, lanesURL, tasksURL, workspaceURL, logURL, milestonesURL]
            .contains { FileManager.default.fileExists(atPath: $0.path) }
        folders = decode([Folder].self, from: foldersURL) ?? [.scratch]
        lanes = decode([Lane].self, from: lanesURL) ?? [Lane("To do")]
        tasks = decode([TaskItem].self, from: tasksURL) ?? []
        taskWorkspace = decode(TaskWorkspace.self, from: workspaceURL) ?? TaskWorkspace()
        reconcileTaskWorkspace()

        if isNewStore && teamKey == nil {
            notes = [Seed.welcome]
            saveNotes()
            saveTasks()
        }
        reconcileFolders()
        reconcileLanes()

        // Before anything can render. A note whose ten days ran out while the
        // app was closed should never be visible, however late the sweep is.
        purgeExpiredTrash()
    }

    /// Makes sure every folder a note claims is one the sidebar lists.
    ///
    /// Without this a note can sit somewhere unreachable: an import brings its
    /// own folders, and these are plain text files, so `folder:` can also be
    /// edited by hand. Scratch is always kept for the same reason — it is where
    /// a note with nowhere else to go ends up.
    private func reconcileFolders() {
        var seen = Set(folders.map(\.id))
        for note in notes where !seen.contains(note.folder.id) {
            folders.append(note.folder)
            seen.insert(note.folder.id)
        }
        if !seen.contains(Folder.scratch.id) { folders.append(.scratch) }
        saveFolders()
    }

    /// Makes sure every lane a task claims is a column on the board, and that
    /// there is at least one column to begin with.
    ///
    /// Same job as `reconcileFolders`, with one extra worry: `tasks.json` is
    /// hand-editable and an imported archive brings its own lanes, so a task
    /// can name a column that isn't there — and a task in no visible column is
    /// a task you can't reach. Lanes discovered this way join the end rather
    /// than displacing the order already chosen.
    private func reconcileLanes() {
        var seen = Set(lanes.map(\.id))
        for task in tasks where !seen.contains(task.lane.id) {
            lanes.append(task.lane)
            seen.insert(task.lane.id)
        }
        // An empty board has no column to drop a new task into, and no header
        // to hang the "new lane" button off.
        if lanes.isEmpty { lanes = [Lane("To do")] }
        saveLanes()
    }

    /// Reads every note file, collapsing duplicate ids left behind by the
    /// filename-churn bug above and deleting the stale files as it goes, so an
    /// affected store heals itself on next launch.
    private func loadNotes() -> [Note] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: notesDir, includingPropertiesForKeys: nil))?
            .filter { $0.pathExtension == "md" } ?? []

        var byId: [UUID: Note] = [:]
        var names: [UUID: String] = [:]

        for url in urls {
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let note = NoteFile.decode(text)

            if let existing = byId[note.id] {
                // Same note, two files. Keep whichever was written last.
                let keepNew = note.updatedAt > existing.updatedAt
                let loserName = keepNew ? names[note.id] : url.lastPathComponent
                if let loserName {
                    try? FileManager.default.removeItem(at: notesDir.appendingPathComponent(loserName))
                }
                if keepNew {
                    byId[note.id] = note
                    names[note.id] = url.lastPathComponent
                }
            } else {
                byId[note.id] = note
                names[note.id] = url.lastPathComponent
            }
        }

        fileNames = names
        return byId.values.sorted { $0.updatedAt > $1.updatedAt }
    }

    /// Reads the trashed notes. Anything under `trash/` without a `deleted:`
    /// stamp is treated as having been trashed just now rather than dropped —
    /// a file moved in by hand should still be recoverable, and giving it the
    /// full ten days is the forgiving reading.
    private func loadTrash() -> [Note] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: trashDir, includingPropertiesForKeys: nil))?
            .filter { $0.pathExtension == "md" } ?? []

        var notes: [Note] = []
        var names: [UUID: String] = [:]

        for url in urls {
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            var note = NoteFile.decode(text)
            if note.deletedAt == nil { note.deletedAt = Clock.now() }
            notes.append(note)
            names[note.id] = url.lastPathComponent
        }

        trashFileNames = names
        return notes.sorted { ($0.deletedAt ?? .distantPast) > ($1.deletedAt ?? .distantPast) }
    }

    private func decode<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return try? d.decode(type, from: data)
    }

    @discardableResult
    private func write<T: Encodable>(_ value: T, to url: URL) -> Bool {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            let data = try e.encode(value)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            return true
        } catch { persistenceError = error.localizedDescription; return false }
    }

    // MARK: - Notes

    func note(id: UUID) -> Note? { notes.first { $0.id == id } }

    /// Merge into the latest value so typing cannot undo a recent rename,
    /// folder move or link change captured by an older view.
    func updateNoteBody(id: UUID, body: String) {
        guard var current = note(id: id), current.body != body else { return }
        current.body = body
        upsert(current, debounced: true)
    }

    /// Created on the first Quick Capture request.
    @discardableResult
    func quickNote(id: UUID) -> Note {
        if let existing = note(id: id) { return existing }
        let note = Note(id: id, title: "Quick notes", folder: .scratch)
        upsert(note)
        return note
    }

    /// `debounced` keeps the in-memory value current immediately but delays the
    /// disk write. Use it while typing: writing a whole file per keystroke is
    /// both slow and what produced the orphaned-file bug.
    func upsert(_ note: Note, debounced: Bool = false) {
        var updated = note
        updated.updatedAt = Clock.now()
        if let i = notes.firstIndex(where: { $0.id == note.id }) {
            notes[i] = updated
        } else {
            notes.insert(updated, at: 0)
        }
        if debounced { scheduleSave(updated) } else { saveNote(updated) }
    }

    private func scheduleSave(_ note: Note) {
        pendingSaves[note.id]?.cancel()
        pendingSaves[note.id] = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, let self else { return }
            self.saveNote(note)
            self.pendingSaves[note.id] = nil
        }
    }

    /// Force out anything still queued — call when a note stops being edited.
    func flushPendingSaves() {
        for (id, task) in Array(pendingSaves) {
            task.cancel()
            if let note = notes.first(where: { $0.id == id }) { saveNote(note) }
        }
        pendingSaves.removeAll()
    }

    @discardableResult
    func newNote(in folder: Folder) -> Note {
        if !folders.contains(folder) {
            folders.append(folder)
            saveFolders()
        }
        let note = Note(title: "", body: "", folder: folder)
        notes.insert(note, at: 0)
        saveNote(note)
        return note
    }

    /// Removes a note outright — the file goes from disk with no way back.
    ///
    /// Private because nothing in the UI should reach it directly any more:
    /// deleting is `trashNote`, and the only routes to real destruction are
    /// emptying the trash, deleting from inside it, or the ten-day purge.
    private func destroyNote(id: UUID) {
        if isTeam {
            var marks = teamNotes
            if marks.onlyHere.remove(id) == nil, !marks.deleted.contains(id) { marks.deleted.append(id) }
            guard save(marks) else { return }
        }
        forgetNote(id: id)
        onNoteChange?()
    }

    private func forgetNote(id: UUID) {
        unwritten.remove(id)
        pendingSaves[id]?.cancel()
        pendingSaves[id] = nil

        if let i = notes.firstIndex(where: { $0.id == id }) {
            notes.remove(at: i)
            if let name = fileNames.removeValue(forKey: id) {
                try? FileManager.default.removeItem(at: notesDir.appendingPathComponent(name))
            }
        }
        if let i = trash.firstIndex(where: { $0.id == id }) {
            trash.remove(at: i)
            if let name = trashFileNames.removeValue(forKey: id) {
                try? FileManager.default.removeItem(at: trashDir.appendingPathComponent(name))
            }
        }
    }

    // MARK: - Trash

    /// How long a trashed note is kept, in whole days.
    static let trashRetentionDays = 10

    /// Moves a note to the trash: out of `notes`, into `trash`, and its file
    /// from `notes/` to `trash/`.
    ///
    /// The file moves rather than being rewritten, so a note whose title has
    /// drifted from its filename keeps the name it already had — and the
    /// notes directory is left holding only notes.
    func trashNote(id: UUID) {
        guard let i = notes.firstIndex(where: { $0.id == id }) else { return }

        // Anything still queued belongs to the version being trashed, and
        // would otherwise write the file back into `notes/` after the move.
        pendingSaves[id]?.cancel()
        pendingSaves[id] = nil

        var note = notes.remove(at: i)
        note.deletedAt = Clock.now()
        trash.insert(note, at: 0)

        let name = fileNames.removeValue(forKey: id) ?? NoteFile.filename(for: note)
        trashFileNames[id] = name
        move(note, named: name, from: notesDir, to: trashDir)
    }

    /// Trashes several notes as one action, so a bulk delete is one pass and
    /// one confirmation rather than a stutter of list updates.
    func trashNotes(ids: some Sequence<UUID>) {
        for id in ids { trashNote(id: id) }
    }

    /// Puts a note back where it came from, clearing its deletion stamp — and
    /// with it the countdown, which is only ever derived from that stamp.
    func restoreNote(id: UUID) {
        guard let i = trash.firstIndex(where: { $0.id == id }) else { return }

        var note = trash.remove(at: i)
        note.deletedAt = nil
        // Its folder may have been deleted while it sat in the trash, in which
        // case it comes back to Scratch rather than to a folder that is gone.
        if !folders.contains(note.folder) { note.folder = .scratch }
        notes.insert(note, at: 0)

        let name = trashFileNames.removeValue(forKey: id) ?? NoteFile.filename(for: note)
        fileNames[id] = name
        move(note, named: name, from: trashDir, to: notesDir)
    }

    /// Destroys one trashed note now, without waiting out its ten days.
    func deleteFromTrash(id: UUID) {
        guard trash.contains(where: { $0.id == id }) else { return }
        destroyNote(id: id)
    }

    func emptyTrash() {
        for note in trash { destroyNote(id: note.id) }
    }

    /// When a note trashed at `deletedAt` stops being recoverable: midnight at
    /// the end of its tenth full day, so a note trashed at 23:59 gets the same
    /// ten days as one trashed at 00:01.
    static func trashExpiry(deletedAt: Date, calendar: Calendar = .current) -> Date {
        let day = calendar.startOfDay(for: deletedAt)
        return calendar.date(byAdding: .day, value: trashRetentionDays + 1, to: day) ?? day
    }

    /// Whole days left before `note` is purged, counting today. Zero means it
    /// goes at tonight's midnight.
    static func trashDaysRemaining(
        _ note: Note,
        asOf now: Date = Clock.now(),
        calendar: Calendar = .current
    ) -> Int {
        guard let deletedAt = note.deletedAt else { return trashRetentionDays }
        let lastDay = calendar.date(
            byAdding: .day, value: -1, to: trashExpiry(deletedAt: deletedAt, calendar: calendar)
        ) ?? now
        let days = calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: lastDay)
        ).day ?? 0
        return max(0, days)
    }

    /// The trashed notes still within their ten days.
    ///
    /// Filtered here rather than trusting the purge to have run: expiry is a
    /// comparison against the clock, so an expired note is invisible whether
    /// or not the sweep that removes its file has happened yet. That makes the
    /// sweep a way of reclaiming disk, not the thing deciding what you see.
    func activeTrash(asOf now: Date = Clock.now()) -> [Note] {
        trash.filter { note in
            guard let deletedAt = note.deletedAt else { return true }
            return Store.trashExpiry(deletedAt: deletedAt) > now
        }
    }

    /// Destroys every trashed note past its ten days. Safe to call as often as
    /// you like — it touches the disk only when something has actually
    /// expired, and expiry lands on midnight, so running it hourly and running
    /// it daily delete the same files at the same observable moments.
    @discardableResult
    func purgeExpiredTrash(asOf now: Date = Clock.now()) -> Int {
        let expired = trash.filter { note in
            guard let deletedAt = note.deletedAt else { return false }
            return Store.trashExpiry(deletedAt: deletedAt) <= now
        }
        for note in expired { destroyNote(id: note.id) }
        return expired.count
    }

    /// Moves a note's file between the two directories, falling back to a
    /// rewrite if the move can't be done — the in-memory lists have already
    /// changed by this point, and a note that exists in one and not the other
    /// would come back from the dead on next launch.
    private func move(_ note: Note, named name: String, from source: URL, to destination: URL) {
        try? FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let to = destination.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: to)

        // The stamp is part of the file, so the text is rewritten rather than
        // the bytes moved — `deleted:` has just been added or cleared.
        if (try? NoteFile.encode(note).write(to: to, atomically: true, encoding: .utf8)) != nil {
            try? FileManager.default.removeItem(at: source.appendingPathComponent(name))
        }
        onNoteChange?()
    }

    // MARK: - Folders

    /// Creates a folder, or hands back the one that already has that name —
    /// typing a name that exists means "that folder", not a mistake.
    @discardableResult
    func addFolder(named name: String) -> Folder? {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let folder = Folder(name)
        if let existing = folders.first(where: { $0 == folder }) { return existing }
        folders.append(folder)
        saveFolders()
        return folder
    }

    /// Renames in place, rewriting the notes inside it to match. Renaming onto
    /// a name that already exists merges the two — the alternative is two rows
    /// that mean the same folder, which nothing downstream could tell apart.
    func renameFolder(_ folder: Folder, to name: String) {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let index = folders.firstIndex(of: folder)
        else { return }

        let renamed = Folder(name)
        if renamed != folder, folders.contains(renamed) {
            folders.remove(at: index)
        } else {
            folders[index] = renamed
        }
        saveFolders()
        reassign(notesIn: folder, to: renamed)
    }

    /// Removing a folder keeps its notes — they fall back to Scratch, which is
    /// why Scratch itself can't be removed.
    func deleteFolder(_ folder: Folder) {
        guard folder != .scratch, let index = folders.firstIndex(of: folder) else { return }
        folders.remove(at: index)
        saveFolders()
        reassign(notesIn: folder, to: .scratch)
    }

    /// Moves notes between folders.
    ///
    /// Deliberately not `upsert`: that stamps `updatedAt`, and filing a note
    /// somewhere else isn't editing it — it would jump to the top of the list
    /// and claim it was edited just now.
    func move(noteIds: some Sequence<UUID>, to folder: Folder) {
        let ids = Set(noteIds)
        for i in notes.indices where ids.contains(notes[i].id) && notes[i].folder != folder {
            notes[i].folder = folder
            saveNote(notes[i])
        }
        if !folders.contains(folder) {
            folders.append(folder)
            saveFolders()
        }
    }

    /// Re-files every note in `folder`, including when only its capitalisation
    /// changed — the note's own copy of the name has to follow the rename.
    private func reassign(notesIn folder: Folder, to destination: Folder) {
        for i in notes.indices
        where notes[i].folder == folder && notes[i].folder.rawValue != destination.rawValue {
            notes[i].folder = destination
            saveNote(notes[i])
        }
    }

    private func saveFolders() { write(folders, to: foldersURL) }

    private func saveNote(_ note: Note) {
        writeNote(note)
        onNoteChange?()
    }

    @discardableResult
    private func writeNote(_ note: Note) -> Bool {
        // A folder move or link change can happen while a typing save is
        // queued. That older snapshot must not overwrite this newer value.
        pendingSaves[note.id]?.cancel()
        pendingSaves[note.id] = nil
        let name = NoteFile.filename(for: note)
        do {
            try FileManager.default.createDirectory(at: notesDir, withIntermediateDirectories: true)
            // Persist the replacement before removing the old title's file.
            try NoteFile.encode(note).write(to: notesDir.appendingPathComponent(name), atomically: true, encoding: .utf8)
            if let previous = fileNames[note.id], previous != name,
               FileManager.default.fileExists(atPath: notesDir.appendingPathComponent(previous).path) {
                try FileManager.default.removeItem(at: notesDir.appendingPathComponent(previous))
            }
            fileNames[note.id] = name
            unwritten.remove(note.id)
            return true
        } catch {
            persistenceError = error.localizedDescription
            unwritten.insert(note.id)
            return false
        }
    }

    private func saveNotes() { notes.forEach(saveNote) }

    /// Writes the whole trash out, rebuilding the filename map — used after an
    /// import, where the notes arrived as values with no files behind them.
    private func saveTrash() {
        try? FileManager.default.createDirectory(at: trashDir, withIntermediateDirectories: true)
        trashFileNames = [:]
        for var note in trash {
            // An imported note that lost its stamp still gets a countdown,
            // rather than sitting in the trash forever.
            if note.deletedAt == nil { note.deletedAt = Clock.now() }
            let name = NoteFile.filename(for: note)
            trashFileNames[note.id] = name
            try? NoteFile.encode(note).write(
                to: trashDir.appendingPathComponent(name), atomically: true, encoding: .utf8
            )
        }
    }

    // MARK: - Lanes

    /// Where a task goes when the lane it named isn't on the board.
    ///
    /// The first column, because that is the one the board treats as the
    /// urgent end — a task with nowhere to go is better surfaced than buried.
    var defaultLane: Lane { lanes.first ?? .priority }

    /// Creates a lane, or hands back the one that already has that name —
    /// as with folders, typing an existing name means "that column".
    @discardableResult
    func addLane(named name: String) -> Lane? {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let lane = Lane(name)
        if let existing = lanes.first(where: { $0 == lane }) { return existing }
        lanes.append(lane)
        saveLanes()
        return lane
    }

    /// Renames in place, re-filing the tasks inside it. Renaming onto a name
    /// that already exists merges the two columns, for the same reason folders
    /// do: two rows meaning one lane is something nothing downstream — the
    /// board, the export, `tasks.json` — could tell apart.
    func renameLane(_ lane: Lane, to name: String) {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let index = lanes.firstIndex(of: lane)
        else { return }

        let renamed = Lane(name)
        if renamed != lane, lanes.contains(renamed) {
            lanes.remove(at: index)
        } else {
            lanes[index] = renamed
        }
        saveLanes()
        reassign(tasksIn: lane, to: renamed)
    }

    /// Removing a lane keeps its tasks — they fall back to the first column
    /// that's left, which is why the last remaining lane can't be removed.
    func deleteLane(_ lane: Lane) {
        guard lanes.count > 1, let index = lanes.firstIndex(of: lane) else { return }
        lanes.remove(at: index)
        saveLanes()
        reassign(tasksIn: lane, to: defaultLane)
    }

    /// Reorders the columns, moving `lane` so it sits at `index` in the list
    /// as it reads *after* the move.
    ///
    /// Taking a destination index rather than SwiftUI's `move(fromOffsets:
    /// toOffset:)` because the board is an `HStack` of columns, not a `List`:
    /// the drag hands over the lane it was dropped on, and "put it where that
    /// one is" is the whole gesture.
    func moveLane(_ lane: Lane, to index: Int) {
        guard let from = lanes.firstIndex(of: lane) else { return }
        let to = max(0, min(index, lanes.count - 1))
        guard from != to else { return }
        lanes.remove(at: from)
        lanes.insert(lane, at: to)
        saveLanes()
    }

    /// Re-files every task in `lane`, including when only its capitalisation
    /// changed — the task's own copy of the name has to follow the rename.
    private func reassign(tasksIn lane: Lane, to destination: Lane) {
        var touched = false
        for i in tasks.indices
        where tasks[i].lane == lane && tasks[i].lane.rawValue != destination.rawValue {
            tasks[i].lane = destination
            touched = true
        }
        if touched { saveTasks() }
    }

    private func saveLanes() { write(lanes, to: lanesURL) }

    // MARK: - Tasks

    /// Adds a task, snapping it to a column that exists.
    ///
    /// Callers name a lane by intent — the calendar's follow-up wants
    /// Delegate, a note's todo wants Priority — and that lane may since have
    /// been deleted. Landing in the default column is better than either
    /// resurrecting a lane the user removed or filing the task somewhere the
    /// board never draws.
    func addTask(_ task: TaskItem) {
        var task = task
        task.ticketKey = teamKey
        guard !tasks.contains(where: { $0.id == task.id }) else { return }
        do { try TaskRelations.validate(task, among: tasks) } catch { persistenceError = error.localizedDescription; return }
        if teamKey != nil {
            task.ticketNumber = nil
            taskWorkspace.deletedTasks?.removeAll { $0 == task.id }
        } else if (task.ticketNumber ?? 0) <= 0 || tasks.contains(where: { $0.ticketNumber == task.ticketNumber }) {
            guard taskWorkspace.lastTicketNumber < Int.max else { persistenceError = "Ticket numbers exhausted."; return }
            taskWorkspace.lastTicketNumber += 1
            task.ticketNumber = taskWorkspace.lastTicketNumber
        } else { taskWorkspace.lastTicketNumber = max(taskWorkspace.lastTicketNumber, task.ticketNumber ?? 0) }
        // Reserve the number before saving the task; a crash can skip a number,
        // but can never give a previously issued number to another task.
        // Record insertion order even for tasks created in the same second;
        // timestamps alone would let random UUIDs decide which one appears first.
        taskWorkspace.taskOrder = [task.id] + manuallyOrderedTasks.map(\.id)
        guard write(taskWorkspace, to: workspaceURL) else { return }
        if !lanes.contains(task.lane) { task.lane = defaultLane }
        // A team task may have a status this Mac has not loaded yet.
        if teamKey == nil, let id = task.statusID, !statuses.contains(where: { $0.id == id }) { task.place(in: status(for: task)) }
        tasks.append(task)
        saveTasks()
    }

    func update(_ task: TaskItem) { update([task]) }

    /// Checks only the result, because a link that is turned around looks circular while
    /// just one of its two tasks has changed.
    func update(_ items: [TaskItem]) {
        var result = tasks, changed: [TaskItem] = []
        for var item in items {
            guard let i = result.firstIndex(where: { $0.id == item.id }) else { continue }
            item.ticketNumber = result[i].ticketNumber
            item.ticketKey = result[i].ticketKey
            result[i] = item
            changed.append(item)
        }
        guard !changed.isEmpty else { return }
        do { for item in changed { try TaskRelations.validate(item, among: result) } } catch { persistenceError = error.localizedDescription; return }
        tasks = result
        saveTasks()
    }

    /// Edits a task's text in place.
    ///
    /// Separate from `update` so the row editor can hand over just the two
    /// fields it shows, without having to carry `done`, `completedAt` and
    /// `lane` through the edit and risk writing back a stale copy of them.
    /// A blank label is a cancelled edit, not a request for a nameless task.
    func edit(taskId: UUID, label: String, meta: String) {
        let label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty, let i = tasks.firstIndex(where: { $0.id == taskId }) else { return }
        tasks[i].label = label
        tasks[i].meta = meta.trimmingCharacters(in: .whitespacesAndNewlines)
        saveTasks()
    }

    func parent(of task: TaskItem) -> TaskItem? { task.parentID.flatMap { id in tasks.first { $0.id == id } } }

    func deleteTask(id: UUID) {
        guard tasks.contains(where: { $0.id == id }) else { return }
        if teamKey != nil || taskWorkspace.taskOrder != nil {
            var workspace = taskWorkspace
            workspace.taskOrder?.removeAll { $0 == id }
            if teamKey != nil { workspace.deletedTasks = (workspace.deletedTasks ?? []) + [id] }
            guard write(workspace, to: workspaceURL) else { return }
            taskWorkspace = workspace
        }
        tasks.removeAll { $0.id == id }
        for i in tasks.indices {
            if tasks[i].parentID == id { tasks[i].parentID = nil }
            tasks[i].blockedBy?.removeAll { $0 == id }
            tasks[i].relatedTo?.removeAll { $0 == id }
            tasks[i].duplicateOf?.removeAll { $0 == id }
        }
        saveTasks()
    }

    func move(taskId: UUID, to lane: Lane) {
        guard let i = tasks.firstIndex(where: { $0.id == taskId }) else { return }
        tasks[i].lane = lane
        if lane == .delegate && tasks[i].meta.isEmpty { tasks[i].meta = "Follow up" }
        if !lanes.contains(lane) {
            lanes.append(lane)
            saveLanes()
        }
        saveTasks()
    }

    /// Places a task before/after a card, or at the end of a status column.
    /// Validate before changing status so a stale drop cannot partially move it.
    /// Only the dragged UUID changes position; filtered-out cards retain theirs.
    @discardableResult
    func placeTask(taskId: UUID, statusID: String, relativeTo anchorID: UUID? = nil,
                   after: Bool = false) -> Bool {
        guard tasks.contains(where: { $0.id == taskId }), statuses.contains(where: { $0.id == statusID }) else { return false }
        if let anchorID {
            guard anchorID != taskId, let anchor = tasks.first(where: { $0.id == anchorID }),
                  status(for: anchor).id == statusID else { return false }
        }
        let current = manuallyOrderedTasks.map(\.id)
        var order = current.filter { $0 != taskId }
        if let anchorID, let index = order.firstIndex(of: anchorID) {
            order.insert(taskId, at: index + (after ? 1 : 0))
        } else {
            let peers = Set(tasks.filter { $0.id != taskId && status(for: $0).id == statusID }.map(\.id))
            let index = order.lastIndex(where: { peers.contains($0) }).map { $0 + 1 } ?? order.count
            order.insert(taskId, at: index)
        }
        if order != current {
            var workspace = taskWorkspace
            workspace.taskOrder = order
            guard write(workspace, to: workspaceURL) else { return false }
            taskWorkspace = workspace
            onTaskChange?()
        }
        if let task = tasks.first(where: { $0.id == taskId }), status(for: task).id != statusID {
            setStatus(taskId: taskId, statusID: statusID)
        }
        return true
    }

    func setDone(taskId: UUID, done: Bool) {
        guard let i = tasks.firstIndex(where: { $0.id == taskId }) else { return }
        let previousCategory = status(for: tasks[i]).category
        tasks[i].done = done
        tasks[i].completedAt = done ? (tasks[i].completedAt ?? Clock.now()) : nil
        if done {
            if previousCategory != .done { tasks[i].statusID = "done" }
            tasks[i].workflow = .done
        } else if tasks[i].workflow?.isClosed == true || status(for: tasks[i]).category.isClosed {
            tasks[i].workflow = .todo; tasks[i].statusID = "todo"
        }
        saveTasks()
    }

    func setWorkflow(taskId: UUID, status: TaskWorkflow) {
        let id = status == .inProgress ? "in_progress" : status.rawValue
        setStatus(taskId: taskId, statusID: id)
    }

    func status(for task: TaskItem) -> TaskBoardStatus {
        if let id = task.statusID, let status = statuses.first(where: { $0.id == id }),
           status.category.isClosed == task.done { return status }
        return builtInStatus(for: task.workflowStatus)
    }

    /// Canceled work has no built-in status, so it shows as done without one of its own.
    func builtInStatus(for category: TaskWorkflow) -> TaskBoardStatus {
        if category == .canceled, let canceled = statuses.first(where: { $0.category == .canceled }) { return canceled }
        return (statuses + TaskBoardStatus.starters).first { $0.id == category.builtInID }!
    }

    func setStatus(taskId: UUID, statusID: String) {
        guard let i = tasks.firstIndex(where: { $0.id == taskId }),
              let status = statuses.first(where: { $0.id == statusID }) else { return }
        // A task waiting for its real status to load already shows in this one.
        if let own = tasks[i].statusID, !statuses.contains(where: { $0.id == own }), self.status(for: tasks[i]).id == statusID { return }
        tasks[i].place(in: status)
        saveTasks()
    }

    func addStatus(name: String, category: TaskWorkflow) throws -> TaskBoardStatus {
        guard canEditStatuses else { throw TaskWorkspaceError.teamStatuses }
        guard TaskWorkflow.personal.contains(category) else { throw TaskWorkspaceError.unknownCategory }
        let name = try validStatusName(name)
        guard statuses.count < 20 else { throw TaskWorkspaceError.tooManyStatuses }
        let status = TaskBoardStatus(id: UUID().uuidString.lowercased(), name: name, category: category)
        let index = statuses.lastIndex(where: { $0.category == category }).map { $0 + 1 } ?? statuses.count
        taskWorkspace.statuses.insert(status, at: index)
        write(taskWorkspace, to: workspaceURL)
        return status
    }

    func updateStatus(id: String, name: String? = nil, position: Int? = nil) throws {
        guard canEditStatuses else { throw TaskWorkspaceError.teamStatuses }
        guard let index = statuses.firstIndex(where: { $0.id == id }) else { throw TaskWorkspaceError.missingStatus }
        let name = try name.map { try validStatusName($0, excluding: id) }
        if let position, !statuses.indices.contains(position) { throw TaskWorkspaceError.invalidPosition }
        var status = statuses[index]
        if let name { status.name = name }
        taskWorkspace.statuses.remove(at: index)
        taskWorkspace.statuses.insert(status, at: position ?? index)
        write(taskWorkspace, to: workspaceURL)
    }

    /// Tasks are moved and saved first, so a failed save cannot leave them
    /// without a status.
    func deleteStatus(id: String, movingTasksTo destinationID: String) throws {
        guard canEditStatuses else { throw TaskWorkspaceError.teamStatuses }
        guard let status = statuses.first(where: { $0.id == id }), id != destinationID,
              let destination = statuses.first(where: { $0.id == destinationID }) else { throw TaskWorkspaceError.missingStatus }
        guard !status.isBuiltIn else { throw TaskWorkspaceError.builtInStatus }
        var moved = tasks
        for i in moved.indices {
            let shown = self.status(for: moved[i])
            if shown.id == id { moved[i].place(in: destination) } else if moved[i].statusID == id { moved[i].place(in: shown) }
        }
        if moved != tasks {
            guard write(moved, to: tasksURL) else { return }
            tasks = moved
        }
        var workspace = taskWorkspace
        workspace.statuses.removeAll { $0.id == id }
        guard write(workspace, to: workspaceURL) else { return }
        taskWorkspace = workspace
    }

    /// Makes a change and returns why it failed or could not be saved, for the
    /// view to show. `nil` means it is safely on disk.
    func failure(of change: () throws -> Void) -> String? {
        clearPersistenceError()
        do { try change() } catch { return error.localizedDescription }
        return persistenceError.map { "Could not save: " + $0 }
    }

    private func validStatusName(_ name: String, excluding id: String? = nil) throws -> String {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 80, name.rangeOfCharacter(from: .newlines) == nil else { throw TaskWorkspaceError.invalidName }
        guard !statuses.contains(where: { $0.id != id && $0.name.caseInsensitiveCompare(name) == .orderedSame }) else { throw TaskWorkspaceError.duplicateName }
        return name
    }

    /// Saved before it is shown, so a failed write leaves the old logo.
    func saveProjectLogo(_ project: String, path: String?) -> Bool {
        var workspace = taskWorkspace, logos = workspace.projectLogos ?? [:]
        logos[project] = path
        workspace.projectLogos = logos.isEmpty ? nil : logos
        guard write(workspace, to: workspaceURL) else { return false }
        taskWorkspace = workspace
        return true
    }

    private func reconcileTaskWorkspace() {
        // Always retain built-in identities for older clients and old task files.
        for status in TaskBoardStatus.starters where !statuses.contains(where: { $0.id == status.id }) {
            taskWorkspace.statuses.append(status)
        }
        taskWorkspace.lastTicketNumber = max(taskWorkspace.lastTicketNumber, tasks.compactMap(\.ticketNumber).max() ?? 0)
        var seen = Set<Int>()
        let order = tasks.indices.sorted {
            tasks[$0].createdAt == tasks[$1].createdAt ? tasks[$0].id.uuidString < tasks[$1].id.uuidString : tasks[$0].createdAt < tasks[$1].createdAt
        }
        // The server numbers team tasks.
        for i in order where teamKey == nil {
            if let number = tasks[i].ticketNumber, number > 0, seen.insert(number).inserted { continue }
            guard taskWorkspace.lastTicketNumber < Int.max else { persistenceError = "Ticket numbers exhausted."; return }
            taskWorkspace.lastTicketNumber += 1
            tasks[i].ticketNumber = taskWorkspace.lastTicketNumber
            seen.insert(taskWorkspace.lastTicketNumber)
        }
        // Recover a column if a task arrives without its workspace metadata. A team's
        // columns come from its server instead.
        for task in tasks where teamKey == nil {
            if let id = task.statusID, !statuses.contains(where: { $0.id == id }) {
                taskWorkspace.statuses.append(TaskBoardStatus(id: id, name: "Recovered \(String(id.prefix(8)))", category: task.workflowStatus))
            }
        }
        if write(taskWorkspace, to: workspaceURL) { saveTasks() }
    }

    /// A todo block reads as "in tasks" when a task with the same label exists.
    /// Derived rather than stored — see the note on `Block`.
    func hasTask(labelled label: String) -> Bool {
        tasks.contains { $0.label == label }
    }

    private func saveTasks() {
        write(tasks, to: tasksURL)
        onTaskChange?()
    }

    // MARK: - Team sync

    /// Replaces the tasks and their order with the result of a sync. Saved before it
    /// is shown, so a failed write leaves the library as it was.
    func applyTeamTasks(_ updated: [TaskItem], order: [UUID]) -> Bool {
        if updated != tasks {
            guard write(updated, to: tasksURL) else { return false }
            tasks = updated
        }
        if order != manuallyOrderedTasks.map(\.id) {
            var workspace = taskWorkspace
            workspace.taskOrder = order
            guard write(workspace, to: workspaceURL) else { return false }
            taskWorkspace = workspace
        }
        return true
    }

    /// Takes the server's list, and shows people under their current names.
    func setPeople(_ list: [TeamPerson]) -> Bool {
        people = list + people.filter { old in !list.contains { $0.id == old.id } }.map { old in
            var old = old
            old.left = true
            return old
        }
        var updated = tasks
        for i in updated.indices where updated[i].assigneeID != nil { assign(updated[i].assignedTo, to: &updated[i]) }
        guard updated != tasks else { return true }
        guard write(updated, to: tasksURL) else { return false }
        tasks = updated
        return true
    }

    /// Replaces the columns with the server's. A task in a column that only this Mac had
    /// moves to the built-in one of the same kind, where teammates already see it.
    /// `confirmed` holds the status the server last gave each task, which stays even
    /// when it is not in the list yet.
    func applyTeamStatuses(_ list: [TaskBoardStatus], confirmed: [UUID: String]) -> Bool {
        let old = Dictionary(statuses.map { ($0.id, $0) }) { first, _ in first }
        var workspace = taskWorkspace
        workspace.statuses = list + TaskBoardStatus.starters.filter { starter in !list.contains { $0.id == starter.id } }
        let new = Dictionary(workspace.statuses.map { ($0.id, $0) }) { first, _ in first }
        var updated = tasks
        for i in updated.indices {
            guard let id = updated[i].statusID else { continue }
            if let status = new[id] {
                if old[id]?.category != status.category { updated[i].place(in: status) }
            } else if confirmed[updated[i].id] != id {
                updated[i].place(in: new[updated[i].workflowStatus.builtInID]!)
            }
        }
        if updated != tasks {
            guard write(updated, to: tasksURL) else { return false }
            tasks = updated
        }
        guard workspace != taskWorkspace else { return true }
        guard write(workspace, to: workspaceURL) else { return false }
        taskWorkspace = workspace
        return true
    }

    func forgetDeletedTask(_ id: UUID) {
        taskWorkspace.deletedTasks?.removeAll { $0 == id }
        if taskWorkspace.deletedTasks?.isEmpty == true { taskWorkspace.deletedTasks = nil }
        write(taskWorkspace, to: workspaceURL)
    }

    /// For an undo after someone deleted the task for good, because the server never reuses an ID.
    func replaceTaskID(_ old: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == old }) else { return }
        let new = UUID()
        func renamed(_ ids: [UUID]?) -> [UUID]? { ids?.map { $0 == old ? new : $0 } }
        tasks[index].id = new
        for i in tasks.indices {
            if tasks[i].parentID == old { tasks[i].parentID = new }
            tasks[i].blockedBy = renamed(tasks[i].blockedBy)
            tasks[i].relatedTo = renamed(tasks[i].relatedTo)
            tasks[i].duplicateOf = renamed(tasks[i].duplicateOf)
        }
        taskWorkspace.taskOrder = renamed(taskWorkspace.taskOrder)
        write(taskWorkspace, to: workspaceURL)
        saveTasks()
    }

    // MARK: - Team notes

    /// Before team notes were shared, Foglio said that notes stay on this Mac. The ones it
    /// finds without this file were written under that promise, so they are not sent.
    private func loadTeamNotes() {
        if let marks = decode(TeamNoteMarks.self, from: teamNotesURL) { teamNotes = marks; return }
        teamNotes.onlyHere = Set((notes + trash).map(\.id))
        // A file without an ID gets a new one at each launch, and would then look new.
        for note in notes where !hasID(note, at: notesDir.appendingPathComponent(fileNames[note.id] ?? "")) { writeNote(note) }
        for note in trash {
            let url = trashDir.appendingPathComponent(trashFileNames[note.id] ?? "")
            if !hasID(note, at: url) { try? NoteFile.encode(note).write(to: url, atomically: true, encoding: .utf8) }
        }
        save(teamNotes)
    }

    private func hasID(_ note: Note, at url: URL) -> Bool {
        (try? String(contentsOf: url, encoding: .utf8))?.range(of: note.id.uuidString, options: .caseInsensitive) != nil
    }

    @discardableResult
    private func save(_ marks: TeamNoteMarks) -> Bool {
        guard write(marks, to: teamNotesURL) else { return false }
        if marks != teamNotes { teamNotes = marks }
        return true
    }

    /// The notes that teammates cannot see yet.
    var unsharedNotes: [Note] { teamNotes.onlyHere.isEmpty ? [] : notes.filter { teamNotes.onlyHere.contains($0.id) } }

    func shareNotes(_ ids: some Sequence<UUID>) {
        var marks = teamNotes
        marks.onlyHere.subtract(ids)
        if save(marks) { onNoteChange?() }
    }

    func setEditing(_ field: NoteField, of note: UUID, _ editing: Bool) {
        if editing { editingNoteFields[note, default: []].insert(field); return }
        guard editingNoteFields[note]?.remove(field) != nil, editingNoteFields[note]?.isEmpty == true else { return }
        stopEditing(note)
    }

    /// Teammates' changes to the note were held back until now.
    func stopEditing(_ note: UUID) {
        if editingNoteFields.removeValue(forKey: note) != nil { onNoteChange?() }
    }

    /// The text must be on disk before the server has it. After a crash, an older file
    /// would otherwise look like a newer edit. A new note is always written, because a
    /// file added by hand has no ID yet.
    func saveBeforeSending(_ id: UUID, new: Bool = false) -> Bool {
        guard let note = note(id: id), new || pendingSaves[id] != nil || unwritten.contains(id) else { return true }
        return writeNote(note)
    }

    /// Writes the result of a sync. Each file is replaced on its own, so after a failed
    /// write the next sync does the rest.
    func applyTeamNotes(_ changed: [Note], removed: Set<UUID>, returned: Set<UUID>, shared: Set<UUID>) -> Bool {
        let before = Dictionary((notes + trash).map { ($0.id, $0) }) { note, _ in note }
        var list = folders, left: Set<Folder> = []
        for note in changed {
            guard place(note) else { return false }
            let old = before[note.id]?.folder
            if let old, old != note.folder { left.insert(old) }
            guard note.deletedAt == nil else { continue }
            if let index = list.firstIndex(of: note.folder) {
                // A teammate changed only the capitals in the folder's name.
                if old == note.folder, old?.rawValue != note.folder.rawValue { list[index] = note.folder }
            } else { list.append(note.folder) }
        }
        for id in removed { forgetNote(id: id) }
        if changed.contains(where: { before[$0.id] == nil }) {
            notes.sort { $0.updatedAt > $1.updatedAt }
            trash.sort { ($0.deletedAt ?? .distantPast) > ($1.deletedAt ?? .distantPast) }
        }
        // Teammates never see an empty folder, so a renamed one must not stay behind here.
        let used = Set((notes + trash).map(\.folder))
        list.removeAll { $0 != .scratch && left.contains($0) && !used.contains($0) }
        if list.map(\.rawValue) != folders.map(\.rawValue) {
            folders = list
            saveFolders()
        }
        var marks = teamNotes
        marks.deleted.removeAll(where: returned.contains)
        marks.onlyHere.subtract(shared)
        return marks == teamNotes || save(marks)
    }

    /// Puts a note in the list and directory it belongs to, and removes its old file last.
    private func place(_ note: Note) -> Bool {
        pendingSaves.removeValue(forKey: note.id)?.cancel()
        let trashed = note.deletedAt != nil, name = NoteFile.filename(for: note)
        let directory = trashed ? trashDir : notesDir, url = directory.appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try NoteFile.encode(note).write(to: url, atomically: true, encoding: .utf8)
        } catch { persistenceError = error.localizedDescription; return false }
        for old in [fileNames[note.id].map(notesDir.appendingPathComponent), trashFileNames[note.id].map(trashDir.appendingPathComponent)] {
            if let old, old.path != url.path { try? FileManager.default.removeItem(at: old) }
        }
        (fileNames[note.id], trashFileNames[note.id]) = trashed ? (nil, name) : (name, nil)
        unwritten.remove(note.id)
        if trashed {
            notes.removeAll { $0.id == note.id }
            if let index = trash.firstIndex(where: { $0.id == note.id }) { trash[index] = note } else { trash.insert(note, at: 0) }
        } else {
            trash.removeAll { $0.id == note.id }
            if let index = notes.firstIndex(where: { $0.id == note.id }) { notes[index] = note } else { notes.insert(note, at: 0) }
        }
        return true
    }

    func forgetDeletedNote(_ id: UUID) {
        var marks = teamNotes
        marks.deleted.removeAll { $0 == id }
        save(marks)
    }

    /// Gives a note a new ID, because the server never reuses the one of a deleted note.
    func replaceNoteID(_ old: UUID) -> UUID? {
        guard var note = note(id: old) ?? trash.first(where: { $0.id == old }) else { return nil }
        note.id = UUID()
        guard place(note) else { return nil }
        forgetNote(id: old)
        return note.id
    }

    var pinTargets: [String] {
        tasks.filter { !$0.done }.map(\.label)
    }

    // MARK: - Import

    /// Replaces everything with an imported archive. Note files that are no
    /// longer represented are removed, so importing into a populated store
    /// leaves it matching the archive rather than merged with it.
    func replaceAll(with archive: Archive) {
        for directory in [notesDir, trashDir] {
            let existing = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
            for url in existing where url.pathExtension == "md" {
                try? FileManager.default.removeItem(at: url)
            }
        }

        notes = archive.notes
        trash = archive.trash ?? []
        if isTeam {
            let imported = Set((notes + trash).map(\.id))
            save(TeamNoteMarks(deleted: teamNotes.deleted.filter { !imported.contains($0) }, onlyHere: teamNotes.onlyHere.intersection(imported)))
        }
        tasks = archive.tasks
        // A person from another team keeps only their name here.
        for i in tasks.indices where !people.contains(where: { $0.id == tasks[i].assigneeID }) { tasks[i].assigneeID = nil }
        for i in tasks.indices where !plan.cycles.contains(where: { $0.id == tasks[i].cycleID }) { tasks[i].cycleID = nil }
        let highWater = taskWorkspace.lastTicketNumber
        taskWorkspace = archive.taskWorkspace ?? TaskWorkspace()
        taskWorkspace.lastTicketNumber = max(highWater, taskWorkspace.lastTicketNumber)
        reconcileTaskWorkspace()
        if let attachments = archive.attachments { try? LibraryAttachments.restore(attachments, at: root) }

        // Older archives carry the folder on each note but no folder list, so
        // the sidebar is rebuilt from whatever arrived. Lanes are the same
        // story one step further on: an archive predating user-made lanes has
        // only the lane named on each task, and `reconcileLanes` rebuilds the
        // board from those.
        folders = archive.folders ?? [.scratch]
        lanes = archive.lanes ?? []
        reconcileFolders()
        reconcileLanes()

        saveNotes()
        saveTrash()
        saveTasks()

        // An archive can be old enough that notes in it are already past their
        // ten days, in which case importing shouldn't hand them back.
        purgeExpiredTrash()
    }
}
