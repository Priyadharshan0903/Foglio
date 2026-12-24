import Foundation
@testable import FoglioCore

@MainActor
func exportTests() {
    Check.suite("Export — bundle contents") {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("foglio-export-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let store = exampleStore(at: tmp.appendingPathComponent("store"))

        guard let root = try? Exporter.export(Exporter.archive(from: store), to: tmp) else {
            Check.expect(false, "export threw")
            return
        }

        let fm = FileManager.default
        Check.expect(
            fm.fileExists(atPath: root.appendingPathComponent("foglio-archive.json").path),
            "writes the archive json"
        )
        Check.expect(
            fm.fileExists(atPath: root.appendingPathComponent("tasks.md").path),
            "writes tasks.md"
        )
        let noteFiles = (try? fm.contentsOfDirectory(atPath: root.appendingPathComponent("notes").path)) ?? []
        Check.equal(noteFiles.count, 4, "writes one markdown file per note")

        Check.expect(!fm.fileExists(atPath: root.appendingPathComponent("log").path), "no daily log folder")
    }

    Check.suite("Legacy libraries and archives keep active data and ignore retired sections") {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("foglio-old-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        try! FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let oldData = Data(#"[{"text":"Legacy content","extra":42}]"#.utf8)
        let files = ["log.json", "milestones.json"].map { root.appendingPathComponent($0) }
        for file in files { try! oldData.write(to: file) }
        let store = Store(root: root)
        store.load()
        Check.expect(store.notes.isEmpty, "old libraries without active notes are not seeded again")
        let note = Note(title: "Draft", body: "**Keep**", pin: "Old goal")
        store.upsert(note)
        let task = TaskItem(label: "Task", lane: store.defaultLane)
        store.addTask(task)
        store.setStatus(taskId: task.id, statusID: "done")
        let expected = Exporter.archive(from: store)
        let folder = try! Exporter.export(expected, to: root)
        let file = folder.appendingPathComponent("foglio-archive.json")
        var json = try! JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
        Check.expect(json["log"] == nil && json["milestones"] == nil, "new archives omit both legacy keys")
        json["log"] = [["kind": "manual", "text": "Historical log"]]
        json["milestones"] = [["title": "Old goal", "steps": []]] as [[String: Any]]
        try! JSONSerialization.data(withJSONObject: json).write(to: file)
        let archive = try! Exporter.importArchive(from: file)
        store.replaceAll(with: archive)
        let reopened = Store(root: root)
        reopened.load()
        Check.equal(Exporter.archive(from: reopened), expected, "note links, Markdown, tickets and completion survive")
        for file in files {
            Check.equal(try? Data(contentsOf: file), oldData, "retired files are left untouched")
        }
    }

    Check.suite("Export — round-trips losslessly") {
        // The plan's verification step: export, re-import into an empty store,
        // and the archives must match exactly.
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("foglio-export-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let source = Store(root: tmp.appendingPathComponent("source"))
        source.load()
        source.addTask(TaskItem(label: "A task with meta", lane: .delegate, meta: "Follow up Thu"))

        let original = Exporter.archive(from: source)
        let root = try! Exporter.export(original, to: tmp)

        let destination = Store(root: tmp.appendingPathComponent("destination"))
        destination.load()
        let imported = try! Exporter.importArchive(from: root)
        destination.replaceAll(with: imported)

        Check.equal(Exporter.archive(from: destination), original, "the whole archive survives export -> import")

        // And it must survive a full reload from disk too, not just in memory.
        let reopened = Store(root: tmp.appendingPathComponent("destination"))
        reopened.load()
        Check.equal(reopened.notes.count, original.notes.count, "notes persist after import")
        Check.equal(reopened.tasks.count, original.tasks.count, "tasks persist after import")
        Check.expect(
            reopened.tasks.contains { $0.meta == "Follow up Thu" },
            "task meta survives the whole trip"
        )
    }

    Check.suite("Export — importing replaces rather than merges") {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("foglio-export-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let store = exampleStore(at: tmp.appendingPathComponent("store"))
        let seeded = store.notes.count

        store.replaceAll(with: Archive(notes: [Note(title: "Only me", body: "solo")]))
        Check.equal(store.notes.count, 1, "import replaces the note set")
        Check.expect(seeded > 1, "the store really did have more before")

        // Stale files must be gone from disk, not just from memory.
        let reopened = Store(root: tmp.appendingPathComponent("store"))
        reopened.load()
        Check.equal(reopened.notes.count, 1, "replaced notes are deleted from disk")
    }

    Check.suite("Export — markdown renderings") {
        let tasks = [
            TaskItem(label: "Open one", lane: .priority, meta: "Due today"),
            TaskItem(label: "Done one", lane: .ordinary, done: true, completedAt: Date()),
        ]
        let md = Exporter.tasksMarkdown(tasks)
        Check.expect(md.contains("## Priority"), "groups by lane")
        Check.expect(md.contains("- [ ] Open one — _Due today_"), "renders an open task with meta")
        Check.expect(md.contains("- [x] Done one"), "renders a completed task as checked")
    }
}
