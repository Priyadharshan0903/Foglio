import Foundation

/// What a team library remembers about its notes besides their Markdown files.
struct TeamNoteMarks: Codable, Equatable {
    /// Deleted for good on this Mac while the server may still have them. Written before
    /// the file goes, so a missing file alone never counts as a delete.
    var deleted: [UUID] = []
    /// Never sent, because they were written while Foglio said that notes stay on this Mac.
    var onlyHere: Set<UUID> = []
}

/// Where the cursor can be in an open note.
enum NoteField { case title, text }
