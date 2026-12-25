#if FOGLIO_DEV
import SwiftUI

struct OrganizationForm: View {
    enum Mode: Equatable {
        case create, join, team(Organization)
        var title: String {
            switch self {
            case .create: "Create organization"
            case .join: "Join organization"
            case .team: "Create team"
            }
        }
        var hint: String {
            switch self {
            case .create: "You’ll own the organization and its first team."
            case .join: "Use the single-use code from your team owner or admin."
            case .team(let org): "Add a team to \(org.name)."
            }
        }
    }

    let session: WorkspaceSession
    let mode: Mode
    let cancel: () -> Void
    @Environment(\.theme) private var theme
    @State private var organization = ""
    @State private var team = ""
    @State private var key = ""
    @State private var code = ""
    @FocusState private var focused: Field?
    private enum Field { case organization, team, key, code }

    private func clean(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var normalizedKey: String { clean(key).uppercased() }
    private var validKey: Bool {
        normalizedKey.range(of: "^[A-Z][A-Z0-9]{0,11}$", options: .regularExpression) != nil
    }
    private var keyHint: String {
        if normalizedKey.isEmpty { return "Leave this blank and Foglio will make one from the team name." }
        return validKey ? "Tasks will have IDs like \(normalizedKey)-1." : "Use 1–12 letters or digits, starting with a letter."
    }
    private var valid: Bool {
        if mode == .join { return !clean(code).isEmpty }
        return (normalizedKey.isEmpty || validKey) && (1...120).contains(clean(team).unicodeScalars.count)
            && (mode != .create || (1...120).contains(clean(organization).unicodeScalars.count))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if mode == .join {
                field("Invite code", "Paste the code here", $code, .code)
            } else {
                if mode == .create { field("Organization name", "Acme Studio", $organization, .organization) }
                field(mode == .create ? "First team" : "Team name", "Platform", $team, .team)
                VStack(alignment: .leading, spacing: 6) {
                    field("Team ID (optional)", "Example: PLAT", $key, .key)
                    Text(keyHint)
                        .font(Theme.font(.label)).foregroundStyle(!normalizedKey.isEmpty && !validKey ? theme.clay : theme.muted)
                }
            }
            if let message = session.message { WorkspaceNotice(message: message) }
            HStack {
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                    .buttonStyle(.flat).foregroundStyle(theme.muted).modifier(SettingsFocus(theme: theme))
                Spacer()
                if session.busy { ProgressView().controlSize(.small) }
                Button(mode.title, action: submit)
                    .buttonStyle(OrganizationButton(theme: theme, primary: true))
                    .modifier(SettingsFocus(theme: theme)).disabled(!valid)
                    .keyboardShortcut(.defaultAction)
            }.font(Theme.font(.body, .medium))
        }.disabled(session.busy).onAppear {
            focused = mode == .join ? .code : (mode == .create ? .organization : .team)
        }
    }

    private func field(_ label: String, _ placeholder: String, _ text: Binding<String>, _ field: Field) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(Theme.font(.label, .medium)).foregroundStyle(theme.text)
            TextField(placeholder, text: text).textFieldStyle(.plain)
                .font(field == .key || field == .code ? Theme.code(.body) : Theme.font(.body)).foregroundStyle(theme.text)
                .focused($focused, equals: field).accessibilityLabel(label)
                .padding(10).background(theme.field, in: RoundedRectangle(cornerRadius: Theme.Radius.control))
                .overlay { RoundedRectangle(cornerRadius: Theme.Radius.control).stroke(focused == field ? theme.accentDeep : theme.line) }
                .onSubmit {
                    if field == .organization { focused = .team }
                    else if field == .team { focused = .key }
                    else { submit() }
                }
        }
    }

    private func submit() {
        guard valid, !session.busy else { return }
        let action: WorkspaceAction
        switch mode {
        case .create: action = .create(organization: clean(organization), team: clean(team), key: normalizedKey)
        case .team(let org): action = .addTeam(organization: org.id, team: clean(team), key: normalizedKey)
        case .join: action = .join(code: clean(code))
        }
        Task { await session.perform(action) }
    }
}

struct OrganizationButton: ButtonStyle {
    let theme: Theme
    var primary = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(Theme.font(.label, .semibold))
            .foregroundStyle(primary ? theme.onAccent : theme.accentDeep)
            .padding(.horizontal, 13).frame(height: Theme.scaled(33))
            .background(primary ? theme.accent : theme.accentSoft, in: RoundedRectangle(cornerRadius: Theme.Radius.control))
            .contentShape(Rectangle()).opacity(enabled ? (configuration.isPressed ? 0.65 : 1) : 0.45)
    }
}

struct WorkspaceNotice: View {
    let message: String
    @Environment(\.theme) private var theme
    var body: some View {
        Label(message, icon: .circleAlert)
            .font(Theme.font(.label)).foregroundStyle(theme.text)
            .fixedSize(horizontal: false, vertical: true)
    }
}
#endif
