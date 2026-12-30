import SwiftUI

enum SettingsPane: String, CaseIterable, Identifiable {
    #if FOGLIO_DEV
    case account, organizations, integrations
    #endif
    case appearance, text, workflow, shortcuts, agents, storage
    var id: String { rawValue }
    var title: String {
        switch self {
        #if FOGLIO_DEV
        case .account: "Account"
        case .organizations: "Organizations"
        case .integrations: "Integrations"
        #endif
        case .appearance: "Appearance"
        case .text: "Fonts & text"
        case .workflow: "Tasks"
        case .agents: "Agent connections"
        case .storage: "Data & storage"
        case .shortcuts: "Shortcuts"
        }
    }
    var subtitle: String {
        switch self {
        #if FOGLIO_DEV
        case .account: "See who is signed in to Foglio on this Mac."
        case .organizations: "Each team shares its tasks and notes. Attached files stay on this Mac."
        case .integrations: "Connect the tools your team already uses."
        #endif
        case .appearance: "Choose the theme, colors, shape and effects of the app."
        case .text: "Choose the fonts and sizes for the app and your notes."
        case .workflow: "Choose how tasks open and the steps they move through."
        case .agents: "Connect your assistants to the workspace on this Mac."
        case .storage: "Find your files, export a backup, or restore your library."
        case .shortcuts: "See every shortcut and choose your own for new notes."
        }
    }
    var symbol: Glyph {
        switch self {
        #if FOGLIO_DEV
        case .account: .user
        case .organizations: .building
        case .integrations: .plug
        #endif
        case .appearance: .palette
        case .text: .type
        case .workflow: .listChecks
        case .agents: .waypoints
        case .storage: .hardDrive
        case .shortcuts: .keyboard
        }
    }
}

/// A titled group of settings. Every row and block draws a line above itself,
/// and the group cuts off the first one.
struct SettingsCard<Content: View>: View {
    let title: String
    var hint: String?
    let content: Content
    @Environment(\.theme) private var theme

    init(_ title: String, hint: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title; self.hint = hint; self.content = content()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(Theme.font(.heading, .semibold)).foregroundStyle(theme.text).accessibilityAddTraits(.isHeader)
                if let hint { Text(hint).font(Theme.font(.label)).foregroundStyle(theme.muted).fixedSize(horizontal: false, vertical: true) }
            }
            VStack(alignment: .leading, spacing: 0) { content }
                .padding(.top, -1).frame(maxWidth: .infinity, alignment: .leading)
                .background(theme.card).clipShape(shape).overlay { shape.strokeBorder(theme.line).allowsHitTesting(false) }
        }.accessibilityElement(children: .contain)
    }
}

/// Anything in a card that is not a title with one control.
struct SettingsBlock<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }.frame(maxWidth: .infinity, alignment: .leading).settingsInset()
    }
}

private struct SettingsInset: ViewModifier {
    @Environment(\.theme) private var theme
    func body(content: Content) -> some View {
        content.padding(.horizontal, 16).padding(.vertical, Theme.spaced(13))
            .overlay(alignment: .top) { Rectangle().fill(theme.lineSoft).frame(height: 1).accessibilityHidden(true) }
    }
}
private extension View {
    func settingsInset() -> some View { modifier(SettingsInset()) }
}

struct SettingsRow<Control: View>: View {
    let title: String
    var hint: String?
    let control: Control
    @Environment(\.theme) private var theme

    init(_ title: String, hint: String? = nil, @ViewBuilder control: () -> Control) {
        self.title = title; self.hint = hint; self.control = control()
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 24) { label; control.fixedSize() }
            VStack(alignment: .leading, spacing: 10) { label; control }
        }.settingsInset()
    }

    private var label: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(Theme.font(.body, .medium)).foregroundStyle(theme.text)
            if let hint { Text(hint).font(Theme.font(.label)).foregroundStyle(theme.muted).fixedSize(horizontal: false, vertical: true) }
        }.frame(minWidth: 180, idealWidth: 180, maxWidth: .infinity, alignment: .leading)
    }
}

/// Green when on, whatever the accent. A gray accent made a switch that was on look off.
struct SettingsSwitch: ViewModifier {
    @Environment(\.theme) private var theme
    func body(content: Content) -> some View {
        content.labelsHidden().toggleStyle(.switch).controlSize(.small).tint(theme.done)
    }
}

struct SettingsToggle: View {
    let title: String
    let hint: String
    @Binding var isOn: Bool

    init(_ title: String, hint: String, isOn: Binding<Bool>) { self.title = title; self.hint = hint; _isOn = isOn }

    var body: some View {
        SettingsRow(title, hint: hint) {
            Toggle(title, isOn: $isOn).modifier(SettingsSwitch())
        }
    }
}

struct SettingsFocus: ViewModifier {
    @Environment(\.theme) private var theme
    @FocusState private var focused: Bool
    func body(content: Content) -> some View {
        content.focused($focused).focusEffectDisabled().overlay {
            RoundedRectangle(cornerRadius: Theme.Radius.control).stroke(focused ? theme.accentDeep : Color.clear, lineWidth: 2)
                .allowsHitTesting(false)
        }
    }
}
