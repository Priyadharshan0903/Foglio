import SwiftUI

extension TaskPullRequest.Status {
    func color(_ theme: Theme) -> Color {
        switch self {
        case .changesRequested: Mark.coral.color(theme)
        case .inReview: Mark.blue.color(theme)
        case .approved: Mark.green.color(theme)
        case .merged: Mark.violet.color(theme)
        case .draft, .closed: theme.muted
        }
    }
}

/// A card's pull requests in one line, with the one that needs attention most.
struct PullRequestLine: View {
    let pullRequests: [TaskPullRequest]
    @Environment(\.theme) private var theme
    var body: some View {
        if let status = pullRequests.map(\.status).min(by: { $0.rawValue < $1.rawValue }) {
            let count = pullRequests.count
            HStack(spacing: 6) {
                GlyphIcon(.pullRequest, .small)
                Text("\(count) \(count == 1 ? "PR" : "PRs") · \(status.label)").font(Theme.font(.label, .medium)).monospacedDigit().lineLimit(1)
            }
            .foregroundStyle(status.color(theme))
            .help(pullRequests.map { "\($0.name): \($0.status.label)" }.joined(separator: "\n"))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(count) \(count == 1 ? "pull request" : "pull requests"), \(status.label)")
        }
    }
}
