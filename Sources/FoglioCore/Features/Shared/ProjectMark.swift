import SwiftUI
import UniformTypeIdentifiers

/// A project's logo, or its initials on the project's own color.
struct ProjectMark: View {
    let name: String
    let store: Store
    var size: CGFloat = 16
    var body: some View {
        Image(nsImage: Self.image(name, store: store, size: size)).resizable().interpolation(.high)
            .frame(width: size, height: size).accessibilityHidden(true)
    }

    private static let images = NSCache<NSString, NSImage>()

    /// One image for pages and native menus.
    @MainActor static func image(_ name: String, store: Store, size: CGFloat = 16) -> NSImage {
        let logo = store.projectLogoURL(name).flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
        let key = "\(logo?.path ?? "initials:" + name)|\(size)" as NSString
        if let image = images.object(forKey: key) { return image }
        let shape = { (rect: NSRect) in NSBezierPath(roundedRect: rect, xRadius: size * 0.22, yRadius: size * 0.22) }
        let image: NSImage
        if let logo, let picture = NSImage(contentsOf: logo) {
            image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
                shape(rect).addClip()
                NSGraphicsContext.current?.imageInterpolation = .high
                picture.draw(in: rect)
                return true
            }
        } else {
            let tile = Mark.named(name).tile
            let text = NSAttributedString(string: initials(name, limit: size < 20 ? 1 : 2), attributes: [
                .font: NSFont.systemFont(ofSize: size * (size < 20 ? 0.66 : 0.46), weight: .semibold), .foregroundColor: tile.ink
            ])
            image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
                tile.fill.setFill(); shape(rect).fill()
                let bounds = text.size()
                text.draw(at: NSPoint(x: (rect.width - bounds.width) / 2, y: (rect.height - bounds.height) / 2))
                return true
            }
        }
        images.setObject(image, forKey: key)
        return image
    }

    /// "Website refresh" is WR and "Foglio" is FO.
    static func initials(_ name: String, limit: Int = 2) -> String {
        let words = name.split { !$0.isLetter && !$0.isNumber }
        let letters = words.count > 1 ? words.prefix(limit).compactMap(\.first).map(String.init).joined() : String((words.first ?? "#").prefix(limit))
        return letters.uppercased()
    }
}

/// A project's mark and name, for items shown outside their project.
struct ProjectLabel: View {
    let name: String
    let store: Store
    /// Off where there is only room for the mark.
    var showsName = true
    @Environment(\.theme) private var theme
    var body: some View {
        HStack(spacing: 6) {
            ProjectMark(name: name, store: store)
            if showsName { Text(name).lineLimit(1) }
        }
            .font(Theme.font(.label)).foregroundStyle(theme.muted).help(name)
            .accessibilityElement(children: .ignore).accessibilityLabel("Project \(name)")
    }
}

/// Menu items that choose or remove a project's logo.
struct ProjectLogoActions: View {
    let name: String
    let store: Store
    var body: some View {
        let hasLogo = store.projectLogoURL(name) != nil
        Button(hasLogo ? "Change Logo…" : "Add Logo…") { choose() }
        if hasLogo { Button("Remove Logo") { apply(nil) } }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.message = "Choose a logo for \(name)."
        panel.prompt = "Use Logo"
        let done: (NSApplication.ModalResponse) -> Void = { if $0 == .OK, let url = panel.url { apply(url) } }
        if let window = NSApp.keyWindow { panel.beginSheetModal(for: window, completionHandler: done) } else { panel.begin(completionHandler: done) }
    }

    private func apply(_ url: URL?) {
        do { try store.setProjectLogo(name, from: url) } catch {
            let alert = NSAlert()
            alert.messageText = "The logo was not changed"
            alert.informativeText = error.localizedDescription
            if let window = NSApp.keyWindow { alert.beginSheetModal(for: window) } else { alert.runModal() }
        }
    }
}
