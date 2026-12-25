#if FOGLIO_DEV
import SwiftUI

struct AccountPage: View {
    let session: WorkspaceSession
    @State private var confirming = false

    var body: some View {
        SettingsCard("Account") {
            if let account = session.signIn?.account {
                SettingsBlock {
                    AccountSummary(account: account) {
                        if session.busy { ProgressView().controlSize(.small).accessibilityLabel("Signing out") }
                        Button("Sign out…") { confirming = true }
                    }
                    if let message = session.message {
                        NoticeBar(message)
                    } else if session.connection == .offline {
                        NoticeBar("Foglio can’t reach the server. You’re still signed in, and your changes are saved on this Mac.")
                    }
                }
            } else {
                SettingsRow("You’re not signed in", hint: "Personal works without an account. Sign in to work with your team.") {
                    Button("Sign in") { session.showSignIn(); Task { await session.startSignIn() } }.buttonStyle(.primaryAction)
                }
                if let problem = session.signIn?.problem { SettingsBlock { NoticeBar(problem.message) } }
            }
        }
        .disabled(session.busy)
        .alert("Sign out of Foglio?", isPresented: $confirming) {
            Button("Cancel", role: .cancel) {}
            Button("Sign out", role: .destructive) { Task { await session.signOut() } }
        } message: {
            Text("Your teams close until you sign in again. Personal stays as it is, and changes that can’t be sent now are kept on this Mac.")
        }
    }
}

/// The person who is signed in, beside what they can do about it.
struct AccountSummary<Actions: View>: View {
    let account: Account
    @ViewBuilder let actions: Actions
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 14) {
            Text(account.name.prefix(1).uppercased()).font(Theme.font(.body, .semibold)).foregroundStyle(theme.text)
                .frame(width: Theme.scaled(38), height: Theme.scaled(38)).background(theme.track, in: Circle()).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(account.name).font(Theme.font(.body, .medium)).foregroundStyle(theme.text)
                Text(account.email).font(Theme.font(.label)).foregroundStyle(theme.muted).truncationMode(.middle)
            }.lineLimit(1).help("\(account.name)\n\(account.email)").accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            HStack(spacing: 8) { actions }.buttonStyle(.secondaryAction).fixedSize()
        }
    }
}
#endif
