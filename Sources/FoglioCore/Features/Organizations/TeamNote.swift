#if FOGLIO_DEV
import CryptoKit
import Foundation

/// The note fields that teammates share, besides the text. The link to a calendar event
/// stays on this Mac.
struct TeamNoteFields: Codable, Equatable {
    var title: String
    var folder: String
    var pin: String?
    var trashed: Bool

    init(title: String, folder: String, pin: String?, trashed: Bool) {
        self.title = Self.line(title)
        self.folder = Folder(Self.line(folder)).rawValue
        self.pin = pin.map(Self.line).flatMap { $0.isEmpty ? nil : $0 }
        self.trashed = trashed
    }

    init(_ note: Note) {
        self.init(title: note.title, folder: note.folder.rawValue, pin: note.pin, trashed: note.deletedAt != nil)
    }

    /// Each value is one line at the top of a note's file, so a line break from a teammate
    /// must not add lines there.
    private static func line(_ text: String) -> String {
        text.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }

    /// The JSON fields that differ from `base`, with null for a cleared value.
    func changes(from base: TeamNoteFields?) -> [String: Any] {
        var json: [String: Any] = [:]
        if title != base?.title { json["title"] = title }
        if folder != base?.folder { json["folder"] = folder }
        if pin != base?.pin { json["pin"] = pin ?? NSNull() }
        if trashed != base?.trashed { json["trashed"] = trashed }
        return json
    }

    /// Fields changed on this Mac stay. Everything else takes the server's value.
    func merged(with server: TeamNoteFields, base: TeamNoteFields) -> TeamNoteFields {
        var result = self
        if title == base.title { result.title = server.title }
        if folder == base.folder { result.folder = server.folder }
        if pin == base.pin { result.pin = server.pin }
        if trashed == base.trashed { result.trashed = server.trashed }
        return result
    }
}

struct TeamNote: Decodable {
    let id: UUID
    let version: Int
    let body: String
    let updatedAt: Date
    let trashedAt: Date?
    let fields: TeamNoteFields

    private enum CodingKeys: CodingKey { case id, version, body, updatedAt, trashedAt, title, folder, pin, trashed }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        version = try values.decode(Int.self, forKey: .version)
        body = try values.decode(String.self, forKey: .body)
        updatedAt = try values.decode(Date.self, forKey: .updatedAt)
        trashedAt = try values.decodeIfPresent(Date.self, forKey: .trashedAt)
        fields = TeamNoteFields(title: try values.decode(String.self, forKey: .title), folder: try values.decode(String.self, forKey: .folder),
                                pin: try values.decodeIfPresent(String.self, forKey: .pin), trashed: try values.decode(Bool.self, forKey: .trashed))
    }

    static let longestBody = 262_144

    /// Stands for a text in the sync file, which would otherwise hold every note twice.
    static func digest(_ body: String) -> String {
        Data(SHA256.hash(data: Data(body.utf8))).base64EncodedString()
    }
}

struct TeamNoteChanges: Decodable {
    struct Change: Decodable {
        let kind: String
        let id: UUID
        /// Absent when the note was deleted.
        let note: TeamNote?
    }
    let changes: [Change]
    let cursor: Int
    let hasMore: Bool
}

/// A note after a write, and the text that write could not save over a teammate's.
struct SavedTeamNote: Decodable {
    let note: TeamNote
    let conflictCopy: TeamNote?
}

/// Sending an operation ID again changes nothing and returns the same conflict copy.
protocol TeamNoteAPI {
    func noteChanges(team: UUID, after cursor: Int) async throws -> TeamNoteChanges
    func createNote(team: UUID, operation: UUID, fields: [String: Any]) async throws -> SavedTeamNote
    func updateNote(team: UUID, id: UUID, operation: UUID, fields: [String: Any]) async throws -> SavedTeamNote
    func deleteNote(team: UUID, id: UUID) async throws
}

extension LocalWorkspaceAPI {
    func noteChanges(team: UUID, after cursor: Int) async throws -> TeamNoteChanges {
        let query = [URLQueryItem(name: "after", value: String(cursor)), URLQueryItem(name: "kind", value: "note")]
        return try TeamChanges.decoder.decode(TeamNoteChanges.self, from: await send("GET", "teams/\(team)/changes", query: query))
    }

    func createNote(team: UUID, operation: UUID, fields: [String: Any]) async throws -> SavedTeamNote {
        try await save("POST", "teams/\(team)/notes", operation, fields)
    }

    func updateNote(team: UUID, id: UUID, operation: UUID, fields: [String: Any]) async throws -> SavedTeamNote {
        try await save("PATCH", "teams/\(team)/notes/\(id)", operation, fields)
    }

    func deleteNote(team: UUID, id: UUID) async throws {
        _ = try await send("DELETE", "teams/\(team)/notes/\(id)", headers: ["Idempotency-Key": UUID().uuidString])
    }

    private func save(_ method: String, _ path: String, _ operation: UUID, _ fields: [String: Any]) async throws -> SavedTeamNote {
        let data = try await send(method, path, body: JSONSerialization.data(withJSONObject: fields), headers: ["Idempotency-Key": operation.uuidString])
        return try TeamChanges.decoder.decode(SavedTeamNote.self, from: data)
    }
}
#endif
