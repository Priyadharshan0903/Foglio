#if FOGLIO_DEV
import Foundation

/// Keeps the notes of one team library in step with the server, the way `TeamTaskSync`
/// does for tasks. The Markdown files stay the working copy, and whatever differs from
/// the last version the server confirmed is still unsent.
@MainActor
final class TeamNoteSync {
    struct Conflict: Equatable { let noteID: UUID; let message: String }
    struct Outcome { var conflict: Conflict?; var problem: String? }

    private struct Request: Codable, Equatable {
        var operation = UUID()
        var fields: TeamNoteFields
        var body: String?
    }
    private struct Confirmed: Codable, Equatable {
        /// The version that `body` belongs to. A new text is based on this one.
        var version: Int
        var body: String
        var fields: TeamNoteFields
        /// A new text that was sent and not answered yet. Sending exactly this again
        /// tells whether it was saved, became a copy or never arrived.
        var request: Request?
    }
    private struct Saved: Codable, Equatable {
        var cursor = 0
        var confirmed: [UUID: Confirmed] = [:]
        /// The first text sent for each note the server has not confirmed. It tells an upload
        /// whose response was lost from a note that somebody else sent.
        var uploads: [UUID: Confirmed] = [:]
        /// Conflict copies made from this Mac's text that the person has not been told about.
        var copies: Set<UUID> = []
    }

    private let store: Store
    private let team: WorkspaceTeam
    private let api: TeamNoteAPI
    private let onNewID: (_ old: UUID, _ new: UUID) -> Void
    private var saved: Saved
    private var written: Saved?
    /// Open notes that a teammate has changed. Nothing is sent for them until they close.
    private var behind: Set<UUID> = []
    private var stopped = false
    private var running = false
    private var url: URL { store.root.appendingPathComponent("team-note-sync.json") }

    init(store: Store, team: WorkspaceTeam, api: TeamNoteAPI, onNewID: @escaping (_ old: UUID, _ new: UUID) -> Void = { _, _ in }) {
        self.store = store; self.team = team; self.api = api; self.onNewID = onNewID
        let url = store.root.appendingPathComponent("team-note-sync.json")
        saved = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } ?? Saved()
    }

    /// Another store may now own this folder, so a request still in flight must not write to it.
    func stop() { stopped = true }

    /// Settles what was sent earlier and receives before it sends, so a text is always
    /// compared with the newest one.
    func run() async throws -> Outcome {
        var outcome = Outcome()
        guard !running, !stopped else { return outcome }
        running = true
        defer { running = false }
        for id in saved.confirmed.filter({ $0.value.request != nil }).keys {
            guard let request = saved.confirmed[id]?.request else { continue }
            try await deliver(request, to: id, &outcome)
            guard !stopped else { return outcome }
        }
        guard try await receive(&outcome) else { return outcome }
        if try await send(&outcome) { _ = try await receive(&outcome) }
        return outcome
    }

    private func note(_ id: UUID) -> Note? { store.note(id: id) ?? store.trash.first { $0.id == id } }

    // MARK: - Receiving

    private func receive(_ outcome: inout Outcome) async throws -> Bool {
        var cursor = saved.cursor, changed: [UUID: TeamNote?] = [:], complete = cursor == 0, replaced = false, more = true
        while more {
            do {
                let page = try await api.noteChanges(team: team.id, after: cursor)
                // An older server also sends tasks here.
                for change in page.changes where change.kind == "note" { changed.updateValue(change.note, forKey: change.id) }
                more = page.hasMore && page.cursor > cursor
                cursor = page.cursor
            } catch let error as WorkspaceError where error.status == 409 && !replaced {
                // The server's data was replaced. Read it from the start.
                (cursor, changed, complete, replaced) = (0, [:], true, true)
            }
            guard !stopped else { return false }
        }
        try apply(changed, cursor: cursor, complete: complete, replaced: replaced, &outcome)
        return true
    }

    private func apply(_ changed: [UUID: TeamNote?], cursor: Int, complete: Bool, replaced: Bool, _ outcome: inout Outcome) throws {
        var next = saved
        // A replaced server may hold older texts, so nothing it confirmed before counts.
        if replaced { (next.confirmed, next.uploads) = ([:], [:]) } else if complete { next.confirmed = next.confirmed.filter { changed[$0.key] != nil } }
        let local = Dictionary((store.notes + store.trash).map { ($0.id, $0) }) { note, _ in note }
        var updated: [UUID: Note] = [:], copies: [Note] = [], removed: Set<UUID> = [], kept: [UUID] = [], returned: Set<UUID> = []
        behind = []

        for (id, server) in changed {
            let before = next.confirmed[id] ?? next.uploads[id], open = local[id] != nil && store.editingNoteIds.contains(id)
            guard let server else {
                if open, before != nil { behind.insert(id); continue }
                (next.confirmed[id], next.uploads[id]) = (nil, nil)
                returned.insert(id)
                guard let before, let note = local[id] else { continue }
                if unsent(note, before) { kept.append(id) } else { removed.insert(id) }
                continue
            }
            let text = TeamNote.digest(server.body), theirs = Confirmed(version: server.version, body: text, fields: server.fields)
            guard let note = local[id] else {
                if store.teamNotes.deleted.contains(id) {
                    guard comesBack(server, text, before) else {
                        next.confirmed[id] = theirs
                        continue
                    }
                    returned.insert(id)
                }
                updated[id] = item(for: server)
                next.confirmed[id] = theirs
                continue
            }
            let mine = TeamNoteFields(note), myText = TeamNote.digest(note.body)
            if before == nil, myText != text {
                // Nothing tells which text is newer, for example after the sync file was lost.
                if open { behind.insert(id); continue }
                copies.append(copy(of: note))
                outcome.conflict = Conflict(noteID: copies.last!.id, message: "“\(note.displayTitle)” had another text on the server. Open the one from this Mac.")
                updated[id] = item(for: server, keeping: note.sourceEventID)
                next.confirmed[id] = theirs
                continue
            }
            let base = before ?? Confirmed(version: server.version, body: text, fields: mine)
            let edited = myText != base.body && myText != text, bothEdited = edited && text != base.body
            var fields = mine.merged(with: server.fields, base: base.fields)
            // New text here outweighs a teammate's delete, or it would be erased with the trash.
            if edited, !mine.trashed { fields.trashed = false }
            var merged = write(fields, over: mine, to: note, server)
            if !edited, myText != text { (merged.body, merged.updatedAt) = (server.body, server.updatedAt) }
            // Two folders with different capitals count as equal, but not here.
            let differs = merged != note || fields != mine
            if open, bothEdited || differs { behind.insert(id); continue }
            if differs { updated[id] = merged }
            next.confirmed[id] = bothEdited ? Confirmed(version: base.version, body: base.body, fields: server.fields)
                                            : theirs
        }
        next.uploads = next.uploads.filter { next.confirmed[$0.key] == nil }

        for id in next.copies where local[id] != nil || updated[id] != nil {
            next.copies.remove(id)
            let name = (updated[id] ?? local[id]!).displayTitle
            if local[id] == nil { updated[id]!.title = Self.copyTitle(name) }
            outcome.conflict = Conflict(noteID: id, message: "“\(name)” was also edited by a teammate. Open your version.")
        }
        // A confirmed note that is missing here without being deleted was lost, for example
        // with a damaged file. Read the whole team again to get it back.
        let lost = next.confirmed.keys.contains { local[$0] == nil && updated[$0] == nil && !store.teamNotes.deleted.contains($0) }
        // The cursor stays while a note is open, so its changes are read again once it closes.
        next.cursor = lost && !complete ? 0 : behind.isEmpty ? cursor : complete ? 0 : saved.cursor

        guard store.applyTeamNotes(copies + updated.values, removed: removed, returned: returned, shared: Set(next.confirmed.keys)) else { throw storageError }
        for id in kept {
            let new = try renew(id)
            outcome.conflict = Conflict(noteID: new, message: "“\(local[id]!.displayTitle)” was deleted by a teammate. Your version was kept.")
        }
        saved = next
        try save()
        if let id = behind.first {
            outcome.problem = "A teammate also changed “\(local[id]!.displayTitle)”. Their changes appear when you click outside the note."
        }
    }

    /// A note that is only in the trash here has nothing worth keeping unless its text is new.
    private func unsent(_ note: Note, _ confirmed: Confirmed) -> Bool {
        let fields = TeamNoteFields(note)
        return TeamNote.digest(note.body) != confirmed.body || (!fields.trashed && fields != confirmed.fields)
    }

    /// A note deleted for good here returns when a teammate has restored or rewritten it since.
    private func comesBack(_ server: TeamNote, _ text: String, _ before: Confirmed?) -> Bool {
        guard let before else { return !server.fields.trashed }
        return text != before.body || (before.fields.trashed && !server.fields.trashed)
    }

    private static func copyTitle(_ title: String) -> String { "\(title.prefix(480)) (conflict copy)" }

    private func copy(of note: Note) -> Note {
        var copy = note
        (copy.id, copy.title) = (UUID(), Self.copyTitle(note.displayTitle))
        return copy
    }

    private func item(for server: TeamNote, keeping event: String? = nil) -> Note {
        var note = Note(id: server.id, body: server.body, sourceEventID: event)
        let empty = TeamNoteFields(note)
        note = write(server.fields, over: empty, to: note, server)
        note.updatedAt = server.updatedAt
        return note
    }

    /// Filing a note is not editing it, so only its title and link change its date.
    private func write(_ new: TeamNoteFields, over old: TeamNoteFields, to note: Note, _ server: TeamNote) -> Note {
        var note = note
        if new.title != old.title { (note.title, note.updatedAt) = (new.title, server.updatedAt) }
        if new.pin != old.pin { (note.pin, note.updatedAt) = (new.pin, server.updatedAt) }
        if new.folder != old.folder { note.folder = Folder(new.folder) }
        if new.trashed != old.trashed { note.deletedAt = new.trashed ? server.trashedAt ?? Clock.now() : nil }
        return note
    }

    // MARK: - Sending

    /// Returns whether the server has something new to read back.
    private func send(_ outcome: inout Outcome) async throws -> Bool {
        var sent = false
        defer { if !stopped { try? save() } }

        let new = store.notes.filter { saved.confirmed[$0.id] == nil }.sorted { ($0.updatedAt, $0.id.uuidString) < ($1.updatedAt, $1.id.uuidString) }
        for id in new.map(\.id) where !behind.contains(id) && !store.teamNotes.onlyHere.contains(id) {
            // A note nobody has written in yet would only clutter the team's list.
            guard let note = store.note(id: id), !(note.title.isEmpty && note.body.isEmpty), fits(note, &outcome) else { continue }
            guard store.saveBeforeSending(id, new: true) else { throw storageError }
            let fields = TeamNoteFields(note), text = TeamNote.digest(note.body)
            if saved.uploads[id] == nil {
                saved.uploads[id] = Confirmed(version: 1, body: text, fields: fields)
                try save()
            }
            do {
                // The note's own ID as the operation makes a repeated create return the note.
                let result = try await api.createNote(team: team.id, operation: id, fields: fields.changes(from: nil).merging(["id": id.uuidString, "body": note.body]) { $1 }).note
                guard !stopped else { return false }
                if result.version == 1, TeamNote.digest(result.body) == text {
                    (saved.confirmed[id], saved.uploads[id]) = (Confirmed(version: 1, body: text, fields: fields), nil)
                }
                sent = true
            } catch let error as WorkspaceError where error.status == 409 || error.status == 404 {
                // The server never reuses the ID of a deleted note.
                guard !stopped else { return false }
                saved.uploads[id] = nil
                _ = try renew(id)
            } catch let error as WorkspaceError where error.status == 400 {
                outcome.problem = problem(id, error.message)
            }
            guard !stopped else { return false }
        }

        for id in (store.notes + store.trash).map(\.id) where !behind.contains(id) {
            guard let confirmed = saved.confirmed[id], let note = note(id) else { continue }
            let fields = TeamNoteFields(note), rewritten = TeamNote.digest(note.body) != confirmed.body
            guard rewritten || fields != confirmed.fields, !rewritten || fits(note, &outcome) else { continue }
            guard store.saveBeforeSending(id) else { throw storageError }
            let request = Request(fields: fields, body: rewritten ? note.body : nil)
            if rewritten {
                saved.confirmed[id]?.request = request
                try save()
            }
            try await deliver(request, to: id, &outcome)
            guard !stopped else { return false }
            sent = true
        }

        for id in store.teamNotes.deleted {
            // Bringing a note back can end between writing its file and clearing its delete.
            if note(id) == nil, let confirmed = saved.confirmed[id] {
                sent = true
                let gone = try await delete(id, confirmed)
                guard !stopped else { return false }
                guard gone else { continue }
                saved.confirmed[id] = nil
                try save()
            }
            store.forgetDeletedNote(id)
        }
        return sent
    }

    /// Only what was sent is confirmed. A teammate's change in the same response arrives
    /// with the next read, where it can be merged.
    private func deliver(_ request: Request, to id: UUID, _ outcome: inout Outcome) async throws {
        guard let confirmed = saved.confirmed[id] else { return }
        var json = request.fields.changes(from: confirmed.fields)
        if let body = request.body { (json["body"], json["baseVersion"]) = (body, confirmed.version) }
        do {
            let result = try await api.updateNote(team: team.id, id: id, operation: request.operation, fields: json)
            guard !stopped else { return }
            var next = Confirmed(version: confirmed.version, body: confirmed.body, fields: request.fields)
            if let body = request.body {
                next.body = TeamNote.digest(body)
                if let copy = result.conflictCopy { saved.copies.insert(copy.id) }
                else if TeamNote.digest(result.note.body) == next.body { next.version = result.note.version }
            }
            saved.confirmed[id] = next
        } catch let error as WorkspaceError where [400, 404, 409].contains(error.status) {
            guard !stopped else { return }
            // After a 404, the next read brings the delete and keeps the text as a new note.
            saved.confirmed[id]?.request = nil
            if error.status == 400 { outcome.problem = problem(id, error.message) }
        }
        try save()
    }

    /// The server deletes only from its trash. Returns false when a teammate has changed the
    /// note in the meantime, so it has to come back.
    private func delete(_ id: UUID, _ confirmed: Confirmed) async throws -> Bool {
        do {
            if !confirmed.fields.trashed {
                let result = try await api.updateNote(team: team.id, id: id, operation: UUID(), fields: ["trashed": true]).note
                guard !stopped, TeamNote.digest(result.body) == confirmed.body else { return false }
                saved.confirmed[id]?.fields.trashed = true
                try save()
            }
            try await api.deleteNote(team: team.id, id: id)
        } catch let error as WorkspaceError where error.status == 404 {
            return true
        } catch let error as WorkspaceError where error.status == 409 {
            return false
        }
        return true
    }

    private func renew(_ id: UUID) throws -> UUID {
        guard let new = store.replaceNoteID(id) else { throw storageError }
        onNewID(id, new)
        return new
    }

    private func fits(_ note: Note, _ outcome: inout Outcome) -> Bool {
        guard note.body.unicodeScalars.count > TeamNote.longestBody else { return true }
        outcome.problem = problem(note.id, "It is too long to share.")
        return false
    }

    private func problem(_ id: UUID, _ reason: String) -> String { "“\(note(id)?.displayTitle ?? "A note")” could not be sent. \(reason)" }

    private var storageError: WorkspaceError {
        WorkspaceError(message: "Couldn’t save team notes on this Mac. \(store.persistenceError ?? "")")
    }

    private func save() throws {
        guard saved != written else { return }
        do {
            try JSONEncoder().encode(saved).write(to: url, options: .atomic)
            written = saved
        } catch {
            throw WorkspaceError(message: "Couldn’t save team notes on this Mac. \(error.localizedDescription)")
        }
    }
}
#endif
