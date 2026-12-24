import AppKit

enum ProjectLogoError: LocalizedError {
    case unreadable
    var errorDescription: String? { "This file could not be read as an image." }
}

/// A small square copy of the chosen picture is kept with the library's
/// attachments, so exports carry it and the original can be moved or deleted.
extension Store {
    static let logoPixels = 128

    func projectLogoURL(_ project: String) -> URL? {
        taskWorkspace.projectLogos?[project].flatMap { InlineMarkdown.attachmentURL($0, baseURL: root) }
    }

    func setProjectLogo(_ project: String, from source: URL?) throws {
        let previous = projectLogoURL(project)
        var path: String?
        if let source {
            guard let png = Self.logo(from: source) else { throw ProjectLogoError.unreadable }
            path = "attachments/\(UUID().uuidString).png"
            let file = root.appendingPathComponent(path!)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try png.write(to: file, options: .atomic)
        }
        guard saveProjectLogo(project, path: path) else {
            if let path { try? FileManager.default.removeItem(at: root.appendingPathComponent(path)) }
            return
        }
        if let previous { try? FileManager.default.removeItem(at: previous) }
    }

    /// The whole picture, centred in a transparent square.
    private static func logo(from source: URL) -> Data? {
        guard let image = NSImage(contentsOf: source), image.isValid, image.size.width > 0, image.size.height > 0,
              let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: logoPixels, pixelsHigh: logoPixels, bitsPerSample: 8, samplesPerPixel: 4,
                                            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        let side = CGFloat(logoPixels), scale = side / max(image.size.width, image.size.height)
        let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        image.draw(in: NSRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
        context.flushGraphics()
        return bitmap.representation(using: .png, properties: [:])
    }
}
