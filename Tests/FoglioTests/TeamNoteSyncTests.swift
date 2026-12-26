#if FOGLIO_DEV
import Foundation
@testable import FoglioCore

/// The rules of the Go server that note sync depends on. The same scenarios also run
/// against the real server when `FOGLIO_TEST_API_PORT` is set.
final class FakeNoteServer: TeamNoteAPI {
    private var notes: [UUID: [String: Any]] = [:]
    private var changed: [UUID: Int] = [:]
    private var bodyVersions: [UUID: Int] = [:]
    private var operations: [UUID: UUID] = [:]
    private var cursor = 0
    var bodies: [String] { notes.values.map { $0["body"] as! String }.sorted() }
    var everything: String { notes.values.map { "\($0)" }.joined() }

    /// Deleted for good by a teammate.
    func erase(_ id: UUID) { notes[id] = nil; record(id) }

    private func record(_ id: UUID) { cursor += 1; changed[id] = cursor }
    private func reject(_ status: Int) -> WorkspaceError { WorkspaceError(inputRejected: true, status: status, message: "Check the fields and try again.") }
    private func decode<T: Decodable>(_ value: Any) throws -> T {
        try TeamChanges.decoder.decode(T.self, from: JSONSerialization.data(withJSONObject: value))
    }
    private func check(_ note: [String: Any]) throws {
        guard (note["title"] as! String).count <= 500, (note["body"] as! String).unicodeScalars.count <= 262_144,
              !(note["folder"] as? String ?? "").trimmingCharacters(in: .whitespaces).isEmpty else { throw reject(400) }
    }
    private func saved(_ id: UUID, _ operation: UUID) throws -> SavedTeamNote {
        guard let note = notes[id] else { throw reject(404) }
        let copy = notes[operation].flatMap { $0["conflictOf"] as? String == id.uuidString ? $0 : nil }
        return try decode(["note": note].merging(copy.map { ["conflictCopy": $0] } ?? [:]) { $1 })
    }
    private func insert(_ id: UUID, _ note: [String: Any]) throws {
        guard changed[id] == nil else { throw reject(409) }
        notes[id] = note.merging(["id": id.uuidString, "version": 1, "createdAt": "2026-01-01T10:00:00.5Z", "updatedAt": "2026-01-01T10:00:00.5Z"]) { $1 }
        bodyVersions[id] = 1
        record(id)
    }

    func noteChanges(team: UUID, after: Int) async throws -> TeamNoteChanges {
        guard after <= cursor else { throw reject(409) }
        let all = changed.filter { $0.value > after }.sorted { $0.value < $1.value }, page = all.prefix(3)
        // A server that does not know about kinds sends tasks as well.
        return try decode(["cursor": page.last?.value ?? cursor, "hasMore": all.count > 3, "changes": [["kind": "task", "id": UUID().uuidString, "task": ["title": "Not a note"]]]
            + page.map { id, _ -> [String: Any] in ["kind": "note", "id": id.uuidString].merging(notes[id].map { ["note": $0] } ?? [:]) { $1 } }])
    }
    func createNote(team: UUID, operation: UUID, fields: [String: Any]) async throws -> SavedTeamNote {
        let id = UUID(uuidString: fields["id"] as! String)!
        if let item = operations[operation] {
            guard item == id else { throw reject(409) }
            return try saved(id, operation)
        }
        let note = ["title": "", "body": "", "pin": NSNull(), "trashed": false, "trashedAt": NSNull(), "conflictOf": NSNull()].merging(fields) { $1 }
        try check(note)
        try insert(id, note)
        operations[operation] = id
        return try saved(id, operation)
    }
    func updateNote(team: UUID, id: UUID, operation: UUID, fields: [String: Any]) async throws -> SavedTeamNote {
        if let item = operations[operation] {
            guard item == id else { throw reject(409) }
            return try saved(id, operation)
        }
        guard var note = notes[id] else { throw reject(404) }
        let version = note["version"] as! Int + 1, body = note["body"] as! String
        note.merge(fields.filter { $0.key != "baseVersion" }) { $1 }
        try check(note)
        if note["body"] as! String != body {
            guard let base = fields["baseVersion"] as? Int else { throw reject(400) }
            if base < bodyVersions[id]! {
                try insert(operation, note.merging(["conflictOf": id.uuidString, "trashed": false, "trashedAt": NSNull()]) { $1 })
                note["body"] = body
            } else { bodyVersions[id] = version }
        }
        (note["version"], note["updatedAt"]) = (version, Date().formatted(.iso8601))
        note["trashedAt"] = note["trashed"] as! Bool ? note["updatedAt"] : NSNull()
        notes[id] = note
        record(id)
        operations[operation] = id
        return try saved(id, operation)
    }
    func deleteNote(team: UUID, id: UUID) async throws {
        guard let note = notes[id] else { throw reject(404) }
        guard note["trashed"] as! Bool else { throw reject(409) }
        erase(id)
    }
}

/// One Mac's connection, which can drop before or after the server has saved.
final class UnreliableNoteAPI: TeamNoteAPI {
    var server: TeamNoteAPI
    var offline = false, loseNextResponse = false
    var writes = 0
    var beforeWrite: (() async -> Void)?
    var beforeRead: (() -> Void)?
    init(_ server: TeamNoteAPI) { self.server = server }

    private func write<T>(_ body: () async throws -> T) async throws -> T {
        if offline { throw URLError(.cannotConnectToHost) }
        if let beforeWrite { self.beforeWrite = nil; await beforeWrite() }
        writes += 1
        let result = try await body()
        if loseNextResponse { loseNextResponse = false; throw URLError(.networkConnectionLost) }
        return result
    }
    func noteChanges(team: UUID, after: Int) async throws -> TeamNoteChanges {
        if offline { throw URLError(.cannotConnectToHost) }
        if let beforeRead { self.beforeRead = nil; beforeRead() }
        return try await server.noteChanges(team: team, after: after)
    }
    func createNote(team: UUID, operation: UUID, fields: [String: Any]) async throws -> SavedTeamNote {
        try await write { try await server.createNote(team: team, operation: operation, fields: fields) }
    }
    func updateNote(team: UUID, id: UUID, operation: UUID, fields: [String: Any]) async throws -> SavedTeamNote {
        try await write { try await server.updateNote(team: team, id: id, operation: operation, fields: fields) }
    }
    func deleteNote(team: UUID, id: UUID) async throws { try await write { try await server.deleteNote(team: team, id: id) } }
}

@MainActor
private final class NoteMac {
    let root: URL, team: WorkspaceTeam, api: UnreliableNoteAPI
    private(set) var store: Store
    private(set) var sync: TeamNoteSync
    init(_ root: URL, _ team: WorkspaceTeam, _ server: TeamNoteAPI) {
        self.root = root; self.team = team; api = UnreliableNoteAPI(server)
        store = Store(root: root, teamKey: team.ticketKey); store.load()
        sync = TeamNoteSync(store: store, team: team, api: api)
    }
    /// Without `saving`, whatever was not on disk yet is lost, as in a crash.
    func relaunch(saving: Bool = true) {
        sync.stop()
        if saving { store.flushPendingSaves() }
        store = Store(root: root, teamKey: team.ticketKey); store.load()
        sync = TeamNoteSync(store: store, team: team, api: api)
    }
    @discardableResult
    func run() async -> TeamNoteSync.Outcome? { try? await sync.run() }
    func add(_ title: String, _ body: String = "", in folder: String = "Scratch") -> UUID {
        let note = Note(title: title, body: body, folder: store.addFolder(named: folder)!)
        store.upsert(note)
        return note.id
    }
    func edit(_ id: UUID, _ change: (inout Note) -> Void) {
        var note = store.note(id: id)!
        change(&note)
        store.upsert(note)
    }
    func body(_ id: UUID) -> String? { store.note(id: id)?.body }
    func trashed(_ id: UUID) -> Bool { store.trash.contains { $0.id == id } }
    var bodies: [String] { (store.notes + store.trash).map(\.body).sorted() }
    /// What teammates should agree on, from memory and from the files.
    var library: [String] {
        let disk = Store(root: root, teamKey: team.ticketKey); disk.load()
        func describe(_ store: Store) -> [String] {
            (store.notes + store.trash).map { "\($0.id) \($0.title) \($0.folder.rawValue) \($0.pin ?? "-") \($0.deletedAt != nil) \($0.body)" }.sorted()
        }
        return describe(store) == describe(disk) ? describe(store) : ["memory and files differ"]
    }
}

@MainActor
func teamNoteSyncTests() async {
    let team = WorkspaceTeam(id: UUID(), name: "Platform", ticketKey: "PLAT")
    let server = FakeNoteServer()
    await noteScenarios("in-memory server", team: team, first: server, second: server)
    await olderNoteScenarios(team)
    await replacedServerScenarios(team)
}

/// Also called with two devices on a disposable server.
@MainActor
func noteScenarios(_ name: String, team: WorkspaceTeam, first: TeamNoteAPI, second: TeamNoteAPI) async {
    Check.suite("Team note sync — \(name)") {}
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("FoglioNotes-\(UUID())")
    defer { try? FileManager.default.removeItem(at: folder) }
    let a = NoteMac(folder.appendingPathComponent("a"), team, first), b = NoteMac(folder.appendingPathComponent("b"), team, second)
    func settle() async { for _ in 0..<3 { await a.run(); await b.run() } }
    var agree: Bool { a.library == b.library }

    let text = "# Plan\n\n---\nid: not-a-field\n---\n- [ ] Ünïcode 🚀 \n\n"
    a.api.offline = true
    let plan = a.add("Plan: “Q1”", text, in: "Research")
    let empty = a.store.newNote(in: .scratch).id
    let failed = await a.run()
    Check.expect(failed == nil && a.body(plan) == text, "an unreachable server changes nothing here")
    a.relaunch()
    a.api.offline = false
    await a.run(); await b.run()
    Check.expect(b.body(plan) == text && b.store.note(id: plan)?.folder == Folder("Research") && b.store.folders.contains(Folder("Research")),
                 "a note made offline reaches the other Mac with its exact text and folder")
    Check.expect(b.store.note(id: empty) == nil, "an empty note is not shared until it is used")
    a.store.trashNote(id: empty); a.store.deleteFromTrash(id: empty)
    await settle()
    let writes = a.api.writes
    await a.run(); a.relaunch(); await a.run()
    Check.expect(a.api.writes == writes && agree, "nothing is sent again without a change, even after a relaunch")

    a.edit(plan) { $0.title = "Roadmap" }
    b.edit(plan) { $0.body = "From B"; $0.pin = "Ship it" }
    await settle()
    Check.expect(agree && a.store.note(id: plan)?.title == "Roadmap" && a.body(plan) == "From B" && a.store.note(id: plan)?.pin == "Ship it",
                 "edits to different fields are both kept")
    b.edit(plan) { $0.pin = nil }
    await settle()
    Check.expect(agree && a.store.note(id: plan)?.pin == nil, "a cleared link is cleared everywhere")

    // Two offline edits of one text.
    a.edit(plan) { $0.body = "A was first" }
    b.edit(plan) { $0.body = "B was second" }
    await a.run()
    let conflict = await b.run()?.conflict
    let copy = conflict.flatMap { b.store.note(id: $0.noteID) }
    Check.expect(b.body(plan) == "A was first" && copy?.body == "B was second" && copy?.title == "Roadmap (conflict copy)",
                 "two edits of one text are both kept, and the app points to the copy")
    await settle()
    Check.expect(agree && a.store.note(id: copy?.id ?? UUID())?.title == "Roadmap (conflict copy)", "both versions reach both Macs")

    var count = a.store.notes.count
    a.edit(plan) { $0.body = "Sent once" }
    a.api.loseNextResponse = true
    await a.run()
    a.edit(plan) { $0.body = "Sent once, then more" }
    a.relaunch()
    await settle()
    Check.expect(agree && a.store.notes.count == count && b.body(plan) == "Sent once, then more", "a lost response does not look like a teammate's edit")
    a.edit(plan) { $0.body = "Lost, but saved" }
    a.api.loseNextResponse = true
    await a.run(); await b.run()
    b.edit(plan) { $0.body = "Lost, but saved. B went on" }
    await b.run()
    await settle()
    Check.expect(agree && a.store.notes.count == count && a.body(plan) == "Lost, but saved. B went on", "nor does a teammate who continues from it cause a copy")

    b.edit(plan) { $0.body = "B again" }
    await b.run()
    a.edit(plan) { $0.body = "A again" }
    a.api.beforeWrite = { b.edit(plan) { $0.body = "B was faster" }; await b.run() }
    a.api.loseNextResponse = true
    await a.run()
    a.edit(plan) { $0.body = "A went on" }
    a.relaunch()
    await settle()
    Check.expect(agree && ["B again", "B was faster", "A again", "A went on"].filter(a.bodies.contains).count >= 3 && a.bodies.contains("A went on") && a.bodies.contains("B was faster"),
                 "a conflict whose response was lost keeps every text")
    count = a.store.notes.count
    await settle()
    Check.equal(a.store.notes.count, count, "and makes no more copies later")
    let lost = a.add("Lost response", "One")
    a.api.loseNextResponse = true
    await a.run()
    a.edit(lost) { $0.body = "Two" }
    await settle()
    Check.expect(agree && b.body(lost) == "Two" && a.store.notes.count == count + 1, "a lost response does not create the note twice")

    // Typing that is sent before its file is written.
    a.store.updateNoteBody(id: lost, body: "Typed")
    await a.run()
    a.relaunch(saving: false)
    Check.equal(a.body(lost), "Typed", "text is on disk before the server has it")
    a.store.updateNoteBody(id: lost, body: "Saved here only")
    a.relaunch()
    await settle()
    Check.expect(agree && b.body(lost) == "Saved here only", "a crash between saving and sending loses nothing")

    // The cursor is in a note.
    a.store.setEditing(.text, of: lost, true)
    b.edit(lost) { $0.body = "Changed elsewhere"; $0.title = "Renamed elsewhere" }
    let other = b.add("Other", "News")
    await b.run()
    let waiting = await a.run()?.problem
    Check.expect(a.body(lost) == "Saved here only" && a.store.note(id: lost)?.title == "Lost response" && waiting != nil && a.body(other) == "News",
                 "an open note does not change under the cursor, and the rest still arrives")
    await a.run()
    a.store.setEditing(.text, of: lost, false)
    await a.run()
    Check.expect(a.body(lost) == "Changed elsewhere" && a.store.note(id: lost)?.title == "Renamed elsewhere", "it catches up when the cursor leaves")
    a.store.setEditing(.text, of: lost, true)
    b.edit(lost) { $0.body = "B while A types" }
    await b.run()
    let before = a.api.writes
    for word in ["A", "A types", "A types on"] { a.store.updateNoteBody(id: lost, body: word); await a.run() }
    Check.expect(a.body(lost) == "A types on" && a.api.writes == before, "typing on over a teammate's edit makes no copy for each pause")
    a.store.stopEditing(lost)
    await settle()
    Check.expect(agree && a.body(lost) == "B while A types" && a.bodies.filter { $0.hasPrefix("A types") } == ["A types on"], "one copy has the whole text afterwards")
    a.store.setEditing(.text, of: lost, true)
    a.store.updateNoteBody(id: lost, body: "Raced")
    a.api.beforeWrite = { b.edit(lost) { $0.body = "B won the race" }; await b.run() }
    await a.run()
    Check.expect(a.body(lost) == "Raced" && a.bodies.filter { $0 == "Raced" }.count == 2, "a conflict found while typing leaves the open text alone")
    a.store.stopEditing(lost)
    await settle()
    Check.expect(agree && a.body(lost) == "B won the race" && a.bodies.filter { $0 == "Raced" }.count == 1, "and the teammate's text appears afterwards")

    // Trash.
    a.store.trashNote(id: other)
    await settle()
    Check.expect(agree && b.trashed(other) && b.store.trash.first { $0.id == other }?.deletedAt != nil, "a deleted note goes to the trash on every Mac")
    b.store.restoreNote(id: other)
    await settle()
    Check.expect(agree && a.body(other) == "News", "and a teammate can restore it")
    a.store.trashNote(id: other)
    b.edit(other) { $0.body = "Still needed" }
    await settle()
    Check.expect(agree && a.body(other) == "Still needed", "new text brings a note back from a teammate's trash")
    a.store.trashNote(id: other)
    await settle()
    a.store.deleteFromTrash(id: other)
    b.store.restoreNote(id: other)
    await b.run()
    await settle()
    Check.expect(agree && a.body(other) == "Still needed", "a note a teammate restored is not erased")
    a.store.trashNote(id: other); a.store.deleteFromTrash(id: other)
    await settle()
    Check.expect(agree && b.store.note(id: other) == nil && !b.trashed(other), "deleting for good reaches the other Mac, even when it was never seen in the trash")

    let shared = a.add("Shared", "Start")
    await settle()
    a.store.trashNote(id: shared); a.store.deleteFromTrash(id: shared)
    b.edit(shared) { $0.body = "Written offline" }
    await a.run()
    let kept = await b.run()?.conflict
    await settle()
    Check.expect(agree && kept.flatMap { a.body($0.noteID) } == "Written offline" && a.store.note(id: shared) == nil && b.store.note(id: shared) == nil,
                 "text written while a teammate deleted the note is kept as a new note")
    let second = a.add("Second", "Start")
    await settle()
    a.store.trashNote(id: second); a.store.deleteFromTrash(id: second)
    b.edit(second) { $0.body = "B edited first" }
    await b.run()
    await settle()
    Check.expect(agree && a.bodies.contains("B edited first"), "a teammate's unseen text is not erased by deleting the note")

    // Folders.
    let one = a.add("One", "1", in: "Reading"), two = a.add("Two", "2", in: "Reading")
    a.store.addFolder(named: "Empty")
    await settle()
    Check.expect(agree && !b.store.folders.contains(Folder("Empty")), "an empty folder is not shared")
    let seen = b.store.note(id: one)?.updatedAt
    a.store.renameFolder(Folder("Reading"), to: "Library")
    await settle()
    Check.expect(agree && b.store.note(id: two)?.folder == Folder("Library") && !b.store.folders.contains(Folder("Reading")) && b.store.note(id: one)?.updatedAt == seen,
                 "a renamed folder is renamed on the other Mac and its notes do not look edited")
    a.store.renameFolder(Folder("Library"), to: "LIBRARY")
    await settle()
    Check.expect(agree && b.store.folders.contains { $0.rawValue == "LIBRARY" }, "so is one where only capitals change")

    // Damage on one Mac.
    let whole = a.library
    try! FileManager.default.removeItem(at: b.root.appendingPathComponent("notes"))
    b.relaunch()
    Check.expect(b.store.notes.isEmpty, "the test removed this Mac's notes")
    await settle()
    Check.expect(a.library == whole && b.library == whole, "missing files are restored and never delete the team's notes")
    a.edit(one) { $0.body = "Newer" }
    await a.run()
    let notes = a.store.notes.count
    try! Data("broken".utf8).write(to: b.root.appendingPathComponent("team-note-sync.json"))
    b.relaunch()
    await settle()
    Check.expect(agree && a.body(one) == "Newer" && a.store.notes.count <= notes + 1 && a.bodies.contains("1"), "a damaged sync file cannot bring back an older text")
    try! FileManager.default.removeItem(at: b.root.appendingPathComponent("team-notes.json"))
    b.relaunch()
    Check.expect(b.store.unsharedNotes.count == b.store.notes.count, "without its marks, a library shares nothing by itself")
    await settle()
    b.edit(one) { $0.body = "After repair" }
    await settle()
    Check.expect(agree && b.store.unsharedNotes.isEmpty && a.body(one) == "After repair", "until the server shows which notes are shared")

    try! Data("Dropped in by hand".utf8).write(to: a.root.appendingPathComponent("notes/hand.md"))
    a.relaunch()
    await settle()
    a.relaunch()
    await settle()
    Check.expect(agree && a.bodies.filter { $0 == "Dropped in by hand" }.count == 1, "a file added by hand is shared once")

    let long = a.add("Long", String(repeating: "x", count: 262_145)), title = a.add(String(repeating: "t", count: 501), "Title"), fine = a.add("Fine", "Fine")
    let problem = await a.run()?.problem
    await b.run()
    Check.expect(problem != nil && b.body(fine) == "Fine" && a.body(long) != nil && b.body(long) == nil && b.body(title) == nil, "one refused note is reported and does not hold up the others")
    for id in [long, title] { a.store.trashNote(id: id); a.store.deleteFromTrash(id: id) }

    let doomed = a.add("Doomed", "Doomed")
    await settle()
    var late = UUID()
    let steps: [(String, () -> Void)] = [
        ("an edit", { a.edit(fine) { $0.body = "Switched away" } }),
        ("a new note", { late = a.add("Late", "Late") }),
        ("a delete", { a.store.trashNote(id: doomed); a.store.deleteFromTrash(id: doomed) }),
    ]
    for (name, change) in steps {
        change()
        a.store.flushPendingSaves()
        var before: (Data?, [String])?
        let state = { (try? Data(contentsOf: a.root.appendingPathComponent("team-note-sync.json")), a.library) }
        a.api.beforeWrite = { before = state(); a.sync.stop() }
        await a.run()
        Check.expect(before.map { $0 == state() } == true, "\(name) that is answered after switching teams changes nothing")
        a.relaunch()
        await settle()
    }
    b.edit(fine) { $0.title = "Renamed by B" }
    await b.run()
    let library = a.library
    a.api.beforeRead = { a.sync.stop() }
    await a.run()
    Check.expect(a.library == library && a.store.note(id: fine)?.title == "Fine", "nor does a read")
    a.relaunch()
    await settle()
    Check.expect(agree && b.body(fine) == "Switched away" && b.body(late) == "Late" && b.body(doomed) == nil && a.store.note(id: fine)?.title == "Renamed by B",
                 "and all of it still arrives next time")
}

@MainActor
private func olderNoteScenarios(_ team: WorkspaceTeam) async {
    Check.suite("Notes from before team notes were shared") {}
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("FoglioOlderNotes-\(UUID())")
    defer { try? FileManager.default.removeItem(at: folder) }
    let root = folder.appendingPathComponent("a"), notes = root.appendingPathComponent("notes")
    try! FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
    let old = Note(title: "Private", body: "Secret")
    try! NoteFile.encode(old).write(to: notes.appendingPathComponent("private.md"), atomically: true, encoding: .utf8)
    try! "No ID here".write(to: notes.appendingPathComponent("plain.md"), atomically: true, encoding: .utf8)
    let server = FakeNoteServer()
    let a = NoteMac(root, team, server), b = NoteMac(folder.appendingPathComponent("b"), team, server)
    _ = a.add("New", "Public")
    await a.run(); a.relaunch(); await a.run()
    a.edit(old.id) { $0.body = "Secret 2" }
    await a.run(); a.relaunch(); await a.run()
    Check.expect(server.bodies == ["Public"] && Set(a.store.unsharedNotes.map(\.body)) == ["Secret 2", "No ID here"], "they stay on this Mac, also after edits and relaunches")
    a.store.trashNote(id: old.id); a.store.restoreNote(id: old.id)
    await a.run()
    Check.equal(server.bodies, ["Public"], "the trash does not share them either")
    a.store.shareNotes([old.id])
    await a.run(); await b.run()
    Check.expect(b.body(old.id) == "Secret 2" && a.store.unsharedNotes.map(\.body) == ["No ID here"], "sharing one sends just that one")
    for plain in a.store.unsharedNotes.map(\.id) { a.store.trashNote(id: plain); a.store.deleteFromTrash(id: plain) }
    a.relaunch()
    await a.run()
    Check.expect(a.store.teamNotes == TeamNoteMarks() && server.bodies == ["Public", "Secret 2"], "deleting one leaves nothing to send")
    let personal = Store(root: folder.appendingPathComponent("personal")); personal.load()
    personal.trashNote(id: personal.notes[0].id); personal.emptyTrash()
    Check.expect(!FileManager.default.fileExists(atPath: personal.root.appendingPathComponent("team-notes.json").path) && personal.teamNotes == TeamNoteMarks(),
                 "a personal library keeps no sharing marks")
    let hostile = try! TeamChanges.decoder.decode(TeamNote.self, from: Data(#"{"id":"\#(UUID())","version":1,"title":"A\nid: \#(old.id)","body":"","folder":"F\r\ndeleted: 2020-01-01T00:00:00Z","pin":"P\u2028x: y","trashed":false,"updatedAt":"2026-01-01T10:00:00Z","trashedAt":null}"#.utf8))
    let written = NoteFile.decode(NoteFile.encode(Note(title: hostile.fields.title, folder: Folder(hostile.fields.folder), pin: hostile.fields.pin)))
    Check.expect(written.id != old.id && written.deletedAt == nil && written.title.hasPrefix("A id:"), "a teammate's title cannot add fields to the file")
}

@MainActor
private func replacedServerScenarios(_ team: WorkspaceTeam) async {
    Check.suite("Team notes after the server's data was replaced") {}
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("FoglioReplaced-\(UUID())")
    defer { try? FileManager.default.removeItem(at: folder) }
    let server = FakeNoteServer()
    let a = NoteMac(folder.appendingPathComponent("a"), team, server), b = NoteMac(folder.appendingPathComponent("b"), team, server)
    let ids = (0..<5).map { a.add("Note \($0)", "Text \($0)") }
    /// A Mac notices a replaced server only when it has read more changes than that one has.
    func edit(_ rounds: Int) async {
        for round in 0..<rounds { a.edit(ids[4]) { $0.pin = "\(round)" }; await a.run() }
        await b.run()
    }
    await edit(30)
    b.edit(ids[0]) { $0.body = "Newest" }
    b.edit(ids[1]) { $0.body = "Unsent" }
    let empty = FakeNoteServer()
    (a.api.server, b.api.server) = (empty, empty)
    for _ in 0..<3 { await a.run(); await b.run() }
    Check.expect(a.library == b.library && Set(ids).isSubset(of: Set(a.store.notes.map(\.id))), "an empty server is filled again from the Macs")
    Check.expect(["Newest", "Text 0", "Unsent", "Text 1", "Text 4"].allSatisfy(a.bodies.contains), "and every version of a text is kept")
    let count = a.store.notes.count
    for _ in 0..<2 { await a.run(); await b.run() }
    Check.equal(a.store.notes.count, count, "once")
    await edit(60)
    let backup = FakeNoteServer()
    _ = try! await backup.createNote(team: team.id, operation: ids[2], fields: ["id": ids[2].uuidString, "title": "Note 2", "body": "x", "folder": "Scratch"])
    _ = try! await backup.updateNote(team: team.id, id: ids[2], operation: UUID(), fields: ["body": "From the backup", "baseVersion": 1])
    (a.api.server, b.api.server) = (backup, backup)
    for _ in 0..<3 { await a.run(); await b.run() }
    Check.expect(a.library == b.library && a.bodies.contains("Text 2") && a.bodies.contains("From the backup"), "a server restored from a backup cannot replace newer text")
}
#endif
