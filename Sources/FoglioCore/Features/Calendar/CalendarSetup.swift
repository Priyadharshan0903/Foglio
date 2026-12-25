import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Chooses where meetings come from.
struct CalendarSetup: View {
    @Bindable var calendar: CalendarSource
    let theme: Theme

    var body: some View {
        SettingsCard("Calendar source", hint: "Foglio reads your meetings without signing in to an account, so it also works where an admin blocks other apps.") {
            SettingsBlock {
                SegmentedControl(title: "Calendar source", selection: $calendar.backend, options: CalendarBackend.allCases.map { ($0, $0.label) }, fills: true)
                VStack(alignment: .leading, spacing: 12) {
                    note(calendar.backend.hint)
                    switch calendar.backend {
                    case .eventKit: access
                    case .subscription: address
                    case .file: file
                    }
                }
                if let status = calendar.status {
                    // What is still missing is a hint. Anything else is a problem.
                    Label(status, icon: calendar.needsSetup ? .circle : .triangleAlert).labelStyle(StatusLabel(quiet: calendar.needsSetup))
                        .font(Theme.font(.label)).foregroundStyle(calendar.needsSetup ? theme.muted : theme.attention)
                }
            }
        }
        .frame(maxWidth: Theme.scaled(600)).environment(\.theme, theme)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(Theme.font(.label)).foregroundStyle(theme.muted).fixedSize(horizontal: false, vertical: true)
    }
    private func reload() { Task { await calendar.reload() } }

    @ViewBuilder private var access: some View {
        switch calendar.access {
        case .granted:
            Label("Connected to the Calendar app", icon: .circleCheck).font(Theme.font(.label, .medium)).foregroundStyle(theme.done)
        case .denied, .restricted:
            Button("Open System Settings") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") { NSWorkspace.shared.open(url) }
            }.buttonStyle(.primaryAction)
        case .unknown:
            Button("Grant Calendar access") { Task { await calendar.requestAccess() } }.buttonStyle(.primaryAction)
        }
    }

    private var address: some View {
        HStack(spacing: 8) {
            TextField("Calendar address", text: $calendar.subscriptionURL, prompt: Text("https://calendar.google.com/calendar/ical/…/basic.ics").foregroundStyle(theme.muted))
                .textFieldStyle(.plain).font(Theme.font(.label)).foregroundStyle(theme.text)
                .padding(.horizontal, 10).frame(height: Theme.Size.control)
                .overlay { RoundedRectangle(cornerRadius: Theme.Radius.control).strokeBorder(theme.line) }
                .onSubmit(reload)
            Button(calendar.isLoading ? "Loading…" : "Load", action: reload).buttonStyle(.primaryAction)
                .disabled(calendar.isLoading || calendar.needsSetup)
        }
    }

    private var file: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                if calendar.importPath == nil {
                    Button("Choose export…", action: chooseImport).buttonStyle(.primaryAction)
                } else {
                    Button("Change…", action: chooseImport).buttonStyle(.secondaryAction)
                    Button("Reload", action: reload).buttonStyle(.secondaryAction)
                }
            }
            if let description = calendar.importDescription {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Reading \(description)").font(Theme.font(.label, .medium)).foregroundStyle(theme.text)
                    note("Foglio watches this location, so a new export is picked up by itself.")
                }
            }
        }
    }

    private func chooseImport() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        // Google names each export differently, so watching a folder also
        // finds the next one.
        panel.canChooseDirectories = true
        panel.allowedContentTypes = [UTType(filenameExtension: "ics") ?? .data, .zip, .folder]
        panel.prompt = "Use this"
        panel.message = "Choose the exported .zip or .ics, or your Downloads folder to pick up each new export."
        if panel.runModal() == .OK, let url = panel.url { calendar.chooseImport(at: url) }
    }
}

private struct StatusLabel: LabelStyle {
    let quiet: Bool
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            if !quiet { configuration.icon }
            configuration.title.fixedSize(horizontal: false, vertical: true)
        }
    }
}
