import AppKit
import QuickLook
import QuickLookThumbnailing
import SwiftUI

/// Files on the open task. A click shows a file in Quick Look.
struct TaskAttachmentList: View {
    let attachments: [TaskAttachment]
    let store: Store
    let onAdd: () -> Void
    let onRemove: (TaskAttachment) -> Void
    let onError: (String?) -> Void
    @State private var preview: URL?
    @Environment(\.theme) private var theme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.control)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Text("Attachments").font(Theme.font(.heading, .medium)).foregroundStyle(theme.text).accessibilityAddTraits(.isHeader)
                Text("\(attachments.count)").font(Theme.font(.label)).monospacedDigit().foregroundStyle(theme.muted)
                    .accessibilityLabel(attachments.count == 1 ? "1 file" : "\(attachments.count) files")
                Spacer(minLength: 0)
                Button(action: onAdd) {
                    GlyphIcon(.plus).foregroundStyle(theme.muted).iconButtonFrame().hoverHighlight(theme, cornerRadius: Theme.Radius.small)
                }.buttonStyle(.flat).help("Attach files").accessibilityLabel("Attach files")
            }
            VStack(spacing: 0) {
                ForEach(attachments) { item in
                    row(item).overlay(alignment: .bottom) {
                        if item.id != attachments.last?.id { Rectangle().fill(theme.lineSoft).frame(height: 1) }
                    }
                }
            }.clipShape(shape).overlay { shape.strokeBorder(theme.line).allowsHitTesting(false) }
        }
        .quickLookPreview($preview)
        .onChange(of: preview) { old, _ in Self.removePreview(old) }
        .onDisappear { Self.removePreview(preview) }
    }

    @ViewBuilder private func row(_ item: TaskAttachment) -> some View {
        let file = store.attachmentURL(item).flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
        HStack(spacing: 6) {
            Button { if let file { show(file, named: item.name) } } label: {
                HStack(spacing: 10) {
                    if let file { FileThumbnail(file: file) } else { GlyphIcon(.ban).foregroundStyle(theme.attention).frame(width: Theme.scaled(26)) }
                    Text(item.name).font(Theme.font(.body)).foregroundStyle(theme.text).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 8)
                    Text(file.map(Self.size) ?? "File is missing").font(Theme.font(.label)).monospacedDigit().foregroundStyle(theme.muted).fixedSize()
                }.frame(maxHeight: .infinity).contentShape(Rectangle())
            }.buttonStyle(.flat).disabled(file == nil).help(file == nil ? "This file is no longer in the library" : "Quick Look \(item.name)")
            ThemedDropdown(title: "Options for \(item.name)", theme: theme, symbol: .ellipsis, placeholder: true, options: (file.map { file in [
                DropdownOption("Quick Look") { show(file, named: item.name) },
                DropdownOption("Open") { if !NSWorkspace.shared.open(file) { onError("No app could open “\(item.name)”.") } },
                DropdownOption("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file]) },
                DropdownOption("Save a copy…") { save(file, named: item.name) },
                .divider
            ] } ?? []) + [DropdownOption("Remove", .trash) { onRemove(item) }])
        }
        .padding(.leading, 10).padding(.trailing, 4).frame(height: Theme.Size.listRow + 4)
        .hoverHighlight(theme, cornerRadius: 0)
    }

    private static func size(_ file: URL) -> String {
        let bytes = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    /// Quick Look titles its window with the file's name, and the library's own
    /// names are only identifiers, so it is given a temporary copy.
    private func show(_ file: URL, named name: String) {
        let folder = Self.previews.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let copy = folder.appendingPathComponent(name.replacingOccurrences(of: "/", with: ":"))
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: file, to: copy)
            preview = copy
        } catch { onError(error.localizedDescription) }
    }
    private static let previews = FileManager.default.temporaryDirectory.appendingPathComponent("foglio-previews", isDirectory: true)
    private static func removePreview(_ copy: URL?) {
        guard let folder = copy?.deletingLastPathComponent(), folder.deletingLastPathComponent().lastPathComponent == previews.lastPathComponent else { return }
        try? FileManager.default.removeItem(at: folder)
    }

    private func save(_ file: URL, named name: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.present {
            guard let target = panel.url else { return }
            do { try Data(contentsOf: file, options: .mappedIfSafe).write(to: target, options: .atomic) }
            catch { onError(error.localizedDescription) }
        }
    }
}

/// The start of a picture or document, or the icon of its type.
struct FileThumbnail: View {
    let file: URL
    @State private var image: NSImage?
    @Environment(\.displayScale) private var scale
    @Environment(\.theme) private var theme
    var body: some View {
        let side = Theme.scaled(26), shape = RoundedRectangle(cornerRadius: 3)
        Image(nsImage: image ?? NSWorkspace.shared.icon(forFile: file.path)).resizable().scaledToFit()
            // Outlined, because most documents start as a white page.
            .clipShape(shape).overlay { if image != nil { shape.strokeBorder(theme.line) } }.frame(width: side, height: side).accessibilityHidden(true)
            .task(id: file) {
                let request = QLThumbnailGenerator.Request(fileAt: file, size: CGSize(width: side, height: side), scale: scale, representationTypes: .thumbnail)
                image = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
            }
    }
}

extension NSSavePanel {
    /// As a sheet on the active window. `done` runs only when the user confirms.
    @MainActor func present(_ done: @escaping () -> Void) {
        let completion: (NSApplication.ModalResponse) -> Void = { if $0 == .OK { done() } }
        if let window = NSApp.keyWindow { beginSheetModal(for: window, completionHandler: completion) } else { begin(completionHandler: completion) }
    }
}
