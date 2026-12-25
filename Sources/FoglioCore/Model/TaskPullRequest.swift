import Foundation

/// A GitHub pull request linked to a team task. It comes from the server and is not
/// part of the task, so it never ends up in an export. The title is untrusted text.
struct TaskPullRequest: Codable, Equatable, Identifiable {
    let repositoryId: Int
    let repository: String
    let number: Int
    let title: String
    let url: String
    let state: String
    let review: String

    /// Two repositories can both have a pull request #7.
    var id: String { "\(repositoryId)/\(number)" }
    var name: String { "\(repository) #\(number)" }

    /// In the order a card shows them: what needs attention comes first.
    enum Status: Int, CaseIterable {
        case changesRequested, inReview, draft, approved, merged, closed
        var label: String {
            switch self {
            case .changesRequested: "Changes requested"
            case .inReview: "In review"
            case .draft: "Draft"
            case .approved: "Approved"
            case .merged: "Merged"
            case .closed: "Closed"
            }
        }
    }

    var status: Status {
        switch (state, review) {
        case ("merged", _): .merged
        case ("closed", _): .closed
        case ("draft", _): .draft
        case (_, "changes_requested"): .changesRequested
        case (_, "approved"): .approved
        default: .inReview
        }
    }

    /// Only a GitHub page is opened, whatever the server sent.
    var page: URL? {
        URL(string: url).flatMap { $0.isGitHubPage ? $0 : nil }
    }

    /// Such as `feature/plat-42-member-directory`. The ticket ID in it links the pull request.
    static func branch(ticketID: String, title: String) -> String {
        let plain = title.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil).lowercased()
        var words = "", length = 0
        for word in plain.split(whereSeparator: { !$0.isASCII || !($0.isLetter || $0.isNumber) }) {
            guard length + word.count < 50 else { break }
            words += "-" + word
            length += word.count + 1
        }
        return "feature/" + ticketID.lowercased() + words
    }
}

extension URL {
    var isGitHubPage: Bool { scheme == "https" && host()?.lowercased() == "github.com" }
}
