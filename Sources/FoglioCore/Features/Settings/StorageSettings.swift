import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Where the library is, and moving it in and out of the app.
struct StorageSettings: View {
    @Bindable var state: AppState
    let store: Store
    @State private var result: (message: String, failed: Bool)?
    @State private var pendingImport: Archive?
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 28) {
            SettingsCard("Your library", hint: "Notes are saved as Markdown files you can read anywhere.") {
                SettingsBlock {
                    HStack(spacing: 32) {
                        count(store.notes.count, "Notes")
                        count(store.tasks.count, "Tasks")
                        count(store.folders.count, "Folders")
                    }
                }
                SettingsRow("Location", hint: (store.root.path as NSString).abbreviatingWithTildeInPath) {
                    Button { NSWorkspace.shared.open(store.root) } label: { Label("Show in Finder", icon: .folder) }.buttonStyle(.secondaryAction)
                }.textSelection(.enabled).help(store.root.path)
            }
            SettingsCard("Export and import") {
                SettingsRow("Export library", hint: "Saves readable Markdown files and a complete archive with attachments.") {
                    Button(action: exportLibrary) { Label("Export…", icon: .upload) }.buttonStyle(.primaryAction)
                }
                SettingsRow("Import library", hint: "Replaces your current library with an archive. Export a backup first.") {
                    Button(action: chooseImport) { Label("Import…", icon: .download) }.buttonStyle(.secondaryAction)
                }
                if let result {
                    SettingsBlock {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            GlyphIcon(result.failed ? .triangleAlert : .circleCheck).foregroundStyle(result.failed ? theme.attention : theme.done)
                            Text(result.message).font(Theme.font(.label)).foregroundStyle(theme.text).textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
        .alert("Replace your library?", isPresented: Binding { pendingImport != nil } set: { if !$0 { pendingImport = nil } }, presenting: pendingImport) { archive in
            Button("Replace library", role: .destructive) { replace(with: archive) }
            Button("Cancel", role: .cancel) {}
        } message: { archive in
            Text("This archive contains \(archive.notes.count) notes and \(archive.tasks.count) tasks. Importing replaces your current library. Export a backup first if you want to keep it.")
        }
    }

    private func count(_ count: Int, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(count.formatted()).font(Theme.font(.title, .medium)).monospacedDigit().foregroundStyle(theme.text)
            Text(label).font(Theme.font(.label)).foregroundStyle(theme.muted)
        }.accessibilityElement(children: .combine)
    }

    private func exportLibrary() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Export here"
        panel.message = "Choose where to write the Foglio export folder."
        guard panel.runModal() == .OK, let parent = panel.url else { return }
        do {
            let root = try Exporter.export(Exporter.archive(from: store), to: parent)
            result = ("Exported to \(root.lastPathComponent)", false)
        } catch { result = ("Export failed: \(error.localizedDescription)", true) }
    }

    private func chooseImport() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = true
        panel.allowedContentTypes = [.json]; panel.prompt = "Import"
        panel.message = "Choose a Foglio export folder or its foglio-archive.json."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { pendingImport = try Exporter.importArchive(from: url) }
        catch { result = ("Import failed: \(error.localizedDescription)", true) }
    }

    private func replace(with archive: Archive) {
        store.clearPersistenceError()
        store.replaceAll(with: archive)
        state.activeNoteId = nil; state.folderFilter = nil; state.search = ""; state.endNoteSelection()
        result = store.persistenceError.map { ("Import failed: " + $0, true) }
            ?? ("Imported \(archive.notes.count) notes and \(archive.tasks.count) tasks", false)
    }
}
