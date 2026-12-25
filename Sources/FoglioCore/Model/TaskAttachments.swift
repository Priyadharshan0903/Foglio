import Foundation

/// A file kept with a task. `path` points into the library's attachments
/// folder, where files have unique names, so the original name is kept here.
struct TaskAttachment: Codable, Equatable, Identifiable {
    var path: String
    var name: String
    var id: String { path }
}

enum TaskAttachmentError: LocalizedError {
    case folder(String), notAFile(String)
    var errorDescription: String? {
        switch self {
        case .folder(let name): "“\(name)” is a folder. Attach its files, or a zip of it."
        case .notAFile(let name): "“\(name)” is not a file that can be attached."
        }
    }
}

extension Store {
    /// Nil when the path leaves the attachments folder, as one from an edited
    /// or imported library could.
    func attachmentURL(_ attachment: TaskAttachment) -> URL? {
        InlineMarkdown.attachmentURL(attachment.path, baseURL: root)
    }

    /// Copies files into the library. Either all of them are added or none.
    /// Links are followed, because archives leave out links and folders, and
    /// documents such as .pages can be folders. A failure removes the new copies
    /// even after a failed save, because nothing refers to them yet.
    func copyAttachments(_ files: [URL]) throws -> [TaskAttachment] {
        var copies: [TaskAttachment] = []
        do {
            for file in files {
                let source = file.resolvingSymlinksInPath()
                let values = try source.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey])
                guard values.isDirectory != true else { throw TaskAttachmentError.folder(file.lastPathComponent) }
                guard values.isRegularFile == true else { throw TaskAttachmentError.notAFile(file.lastPathComponent) }
                copies.append(TaskAttachment(path: try LibraryAttachments.copy(source, into: root), name: file.lastPathComponent))
            }
        } catch {
            for copy in copies { if let file = attachmentURL(copy) { try? FileManager.default.removeItem(at: file) } }
            throw error
        }
        return copies
    }

    /// Removes files that no task, note or project uses. Skipped after a failed
    /// save, because the library on disk may still refer to them.
    func removeUnusedAttachments(_ attachments: [TaskAttachment]) {
        guard !attachments.isEmpty, persistenceError == nil else { return }
        let texts = tasks.map(\.meta) + notes.map(\.body) + trash.map(\.body)
        let kept = Set(tasks.flatMap { $0.attachments ?? [] }.map(\.path)).union(taskWorkspace.projectLogos?.values.map { $0 } ?? [])
        for attachment in attachments where !kept.contains(attachment.path) && !texts.contains(where: { $0.contains(attachment.path) }) {
            if let file = attachmentURL(attachment) { try? FileManager.default.removeItem(at: file) }
        }
    }
}
