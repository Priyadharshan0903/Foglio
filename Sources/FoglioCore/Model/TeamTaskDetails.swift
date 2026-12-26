import Foundation

/// What only the server knows about a team task. Nobody can edit it.
struct TeamTaskDetails: Codable, Equatable {
    /// `nil` when it is not known, or after that account was deleted.
    var createdBy: UUID?
    var startedAt: Date?
    var canceledAt: Date?
}
