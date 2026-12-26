import AppKit
import SwiftUI
@testable import FoglioCore

@MainActor
func taskWorkspaceTests() {
    func fresh() -> (Store, URL) {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("foglio-workflow-\(UUID())")
        let store = Store(root: root); store.load()
        return (store, root)
    }
    Check.suite("Project logos — stored, exported and removed") {
        let (store, root) = fresh()
        defer { try? FileManager.default.removeItem(at: root) }
        func files() -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("attachments").path)) ?? [] }
        Check.expect(!String(decoding: try! JSONEncoder().encode(store.taskWorkspace), as: UTF8.self).contains("projectLogos"), "libraries without logos are saved as before")
        let picture = root.appendingPathComponent("picture.png"), text = root.appendingPathComponent("text.png")
        let wide = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 900, pixelsHigh: 300, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        try! wide.representation(using: .png, properties: [:])!.write(to: picture)
        try! Data("not an image".utf8).write(to: text)
        try! store.setProjectLogo("Atlas", from: picture)
        let first = store.projectLogoURL("Atlas")
        let saved = first.flatMap { NSBitmapImageRep(data: try! Data(contentsOf: $0)) }
        Check.expect(saved?.pixelsWide == 128 && saved?.pixelsHigh == 128, "a logo is stored as a small square")
        Check.expect((try? store.setProjectLogo("Atlas", from: text)) == nil && store.projectLogoURL("Atlas") == first, "a file that is not an image keeps the old logo")
        let reload = Store(root: root); reload.load()
        Check.equal(reload.projectLogoURL("Atlas"), first, "the logo stays after restarting")
        let (target, other) = fresh()
        defer { try? FileManager.default.removeItem(at: other) }
        target.replaceAll(with: Exporter.archive(from: store))
        Check.expect(target.projectLogoURL("Atlas").map { FileManager.default.fileExists(atPath: $0.path) } == true, "an archive carries the logo")
        try! store.setProjectLogo("Atlas", from: picture)
        Check.equal(files().count, 1, "replacing a logo removes the old copy")
        try! store.setProjectLogo("Atlas", from: nil)
        Check.expect(store.projectLogoURL("Atlas") == nil && files().isEmpty, "removing a logo removes its copy")
        Check.expect(FileManager.default.fileExists(atPath: picture.path), "the chosen file is never touched")
        try! store.setProjectLogo("Atlas", from: picture)
        let kept = store.projectLogoURL("Atlas"), workspace = root.appendingPathComponent("task-workspace.json")
        try! FileManager.default.removeItem(at: workspace)
        try! FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        var failure: Error?
        do { try store.setProjectLogo("Atlas", from: picture) } catch { failure = error }
        Check.expect(failure?.localizedDescription.hasPrefix("Could not save") == true, "a logo that could not be saved says so")
        Check.expect(store.projectLogoURL("Atlas") == kept && files().count == 1, "and the old logo stays")
        Check.equal(["Website refresh", "Foglio", "q3-launch plan", "日本語", "—"].map { ProjectMark.initials($0) }, ["WR", "FO", "QL", "日本", "#"], "avatars use the project's initials")
    }
    Check.suite("Ticket IDs — migration, restart, deletion, and import") {
        let (store, root) = fresh()
        defer { try? FileManager.default.removeItem(at: root) }
        let older = TaskItem(label: "Legacy title", meta: "Project: Legacy\n- [ ] Keep this", createdAt: Date(timeIntervalSince1970: 1))
        let newer = TaskItem(label: "Later task", createdAt: Date(timeIntervalSince1970: 2))
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        try! encoder.encode([newer, older]).write(to: root.appendingPathComponent("tasks.json"))
        let migrated = Store(root: root); migrated.load()
        let first = migrated.tasks.first { $0.id == older.id }!
        Check.equal(first.ticketID, "FOG-1", "older tasks receive earlier ticket numbers")
        Check.equal(first.label, older.label, "migration never rewrites titles")
        Check.equal(first.meta, older.meta, "migration never rewrites Markdown")
        Check.equal(migrated.tasks.first { $0.id == newer.id }?.ticketID, "FOG-2", "legacy tasks receive unique numbers")
        let reload = Store(root: root); reload.load()
        Check.equal(reload.tasks.first { $0.id == older.id }?.ticketID, first.ticketID, "IDs stay stable after restarting")
        reload.deleteTask(id: newer.id)
        let third = TaskItem(label: "New task"); reload.addTask(third)
        Check.equal(reload.tasks.last?.ticketID, "FOG-3", "deleting the highest ticket does not reuse its number")
        var edited = reload.tasks.last!; edited.ticketNumber = 99; edited.label = "Renamed"
        reload.update(edited)
        Check.equal(reload.tasks.last?.ticketID, "FOG-3", "editing cannot change a ticket number")
        reload.addTask(edited)
        Check.equal(reload.tasks.count, 2, "adding an existing UUID does not duplicate it")
        let archive = Exporter.archive(from: reload)
        Check.equal(archive.taskWorkspace?.lastTicketNumber, 3, "archive preserves the allocation high-water mark")
        reload.replaceAll(with: Archive(tasks: [older]))
        Check.equal(reload.tasks.first?.ticketID, "FOG-4", "importing older data does not reuse a issued number")
        Check.expect(reload.tasks.first?.matches("FOG-4") == true, "ticket IDs are searchable")
        Check.equal(store.tasks.count, 0, "migration fixtures do not affect other in-memory stores")
    }
    Check.suite("Statuses — stable identity, categories, completion, and export") {
        let (store, root) = fresh()
        defer { try? FileManager.default.removeItem(at: root) }
        do {
            let blocked = try store.addStatus(name: "Blocked", category: .inProgress)
            let shipped = try store.addStatus(name: "Shipped", category: .done)
            let task = TaskItem(label: "A task", priority: .high, project: "Studio", assignee: "Me", labels: ["Release"], dueDate: Date(timeIntervalSince1970: 99999), estimate: 3)
            store.addTask(task)
            store.setStatus(taskId: task.id, statusID: blocked.id)
            try store.updateStatus(id: blocked.id, name: "Waiting on review", position: 0)
            let current = store.tasks.last!
            Check.equal(store.status(for: current).id, blocked.id, "renaming keeps task status identity")
            Check.equal(store.status(for: current).name, "Waiting on review", "renaming updates the displayed name")
            Check.equal(store.statuses.first?.id, blocked.id, "reordering changes board order")
            Check.expect(!current.done, "an active category remains open")
            store.setStatus(taskId: task.id, statusID: shipped.id)
            Check.expect(store.tasks.last!.done, "a custom Done category completes a task")
            store.setStatus(taskId: task.id, statusID: blocked.id)
            Check.expect(store.tasks.last!.completedAt == nil, "reopening clears the completion date")
            store.setDone(taskId: task.id, done: true)
            Check.equal(store.tasks.last?.statusID, "done", "the ordinary completion action uses the Done identity")
            store.setDone(taskId: task.id, done: false)
            Check.equal(store.status(for: store.tasks.last!).id, "todo", "ordinary reopening puts a task in To do")
            store.setStatus(taskId: task.id, statusID: blocked.id)
            let reloaded = Store(root: root); reloaded.load()
            Check.equal(reloaded.statuses, store.statuses, "status names and ordering survive relaunch")
            Check.equal(reloaded.tasks.last?.estimate, 3, "task properties survive relaunch")
            Check.equal(reloaded.tasks.last?.labels, ["Release"], "labels survive relaunch")
            let archive = Exporter.archive(from: store)
            let (destination, targetRoot) = fresh()
            defer { try? FileManager.default.removeItem(at: targetRoot) }
            destination.replaceAll(with: archive)
            Check.equal(destination.statuses, store.statuses, "export/import preserves custom workflow")
            Check.equal(destination.tasks.last?.project, "Studio", "export/import preserves structured task properties")
            Check.expect(Exporter.tasksMarkdown(store.tasks).contains("Priority: High"), "readable export includes task priority")
            Check.expect(Exporter.tasksMarkdown(store.tasks).contains("Project: Studio"), "readable export includes project metadata")
            Check.expect(Exporter.tasksMarkdown(store.tasks, statuses: store.statuses).contains("Waiting on review"), "readable export uses the custom status name")
            Check.expect(Exporter.tasksMarkdown(store.tasks).contains(store.tasks.last!.ticketID), "readable export includes ticket IDs")
            for name in ["", "To do", "waiting ON REVIEW", "Bad\nName"] {
                do { _ = try store.addStatus(name: name, category: .todo); Check.expect(false, "invalid names must fail") }
                catch { Check.expect(true, "empty, duplicate, and multiline names are rejected") }
            }
            let before = store.statuses
            do { try store.updateStatus(id: blocked.id, name: "Changed", position: 999); Check.expect(false, "bad position must fail") }
            catch { Check.equal(store.statuses, before, "invalid update leaves statuses intact") }
        } catch { Check.expect(false, "workflow check failed: \(error)") }
    }
    Check.suite("Statuses — deleting moves the tasks first") {
        let (store, root) = fresh()
        defer { try? FileManager.default.removeItem(at: root) }
        let testing = try! store.addStatus(name: "Testing", category: .inProgress)
        let shipped = try! store.addStatus(name: "Shipped", category: .done)
        let open = TaskItem(label: "Open"), closed = TaskItem(label: "Closed"), other = TaskItem(label: "Other")
        for task in [open, closed, other] { store.addTask(task) }
        store.setStatus(taskId: open.id, statusID: testing.id); store.setStatus(taskId: closed.id, statusID: shipped.id)
        @MainActor func task(_ item: TaskItem, in store: Store) -> TaskItem { store.tasks.first { $0.id == item.id }! }
        let order = store.manuallyOrderedTasks.map(\.id), before = store.tasks, statuses = store.statuses
        for (id, destination) in [("todo", "done"), (testing.id, testing.id), (testing.id, "gone"), ("gone", "todo")] {
            Check.expect(store.failure { try store.deleteStatus(id: id, movingTasksTo: destination) } != nil, "a built-in, unknown or equal status is refused")
        }
        Check.expect(store.tasks == before && store.statuses == statuses, "a refused delete changes nothing")
        Check.expect(store.failure { try store.deleteStatus(id: testing.id, movingTasksTo: "backlog") } == nil, "a custom status can be deleted")
        Check.expect(!store.statuses.contains { $0.id == testing.id }, "the deleted status leaves the board")
        Check.equal(store.status(for: task(open, in: store)).id, "backlog", "its tasks move to the chosen status")
        Check.equal(task(other, in: store), before.first { $0.id == other.id }!, "other tasks do not change")
        Check.equal(store.manuallyOrderedTasks.map(\.id), order, "the task order stays")
        Check.expect(store.failure { try store.deleteStatus(id: shipped.id, movingTasksTo: "todo") } == nil, "a custom done status can be deleted")
        Check.expect(!task(closed, in: store).done && task(closed, in: store).completedAt == nil, "moving out of a done status reopens the task")
        let reloaded = Store(root: root); reloaded.load()
        Check.equal(reloaded.statuses, store.statuses, "the deletion survives relaunch")
        Check.equal(reloaded.status(for: task(open, in: reloaded)).id, "backlog", "moved tasks survive relaunch")

        let brief = try! store.addStatus(name: "Brief", category: .inProgress)
        store.setStatus(taskId: other.id, statusID: brief.id)
        let removed = task(other, in: store)
        store.deleteTask(id: other.id)
        try! store.deleteStatus(id: brief.id, movingTasksTo: "todo")
        store.addTask(removed)
        Check.equal(task(other, in: store).statusID, "in_progress", "undo after deleting its status keeps the category")
        let undone = Store(root: root); undone.load()
        Check.equal(undone.statuses, store.statuses, "undo does not bring back a recovered column")

        let late = try! store.addStatus(name: "Late", category: .todo)
        store.setStatus(taskId: open.id, statusID: late.id)
        let path = root.appendingPathComponent("tasks.json")
        try! FileManager.default.removeItem(at: path)
        try! FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        Check.expect(store.failure { try store.deleteStatus(id: late.id, movingTasksTo: "done") } != nil, "a failed save is reported")
        Check.expect(store.statuses.contains { $0.id == late.id } && store.status(for: task(open, in: store)).id == late.id, "a failed save keeps the status and its tasks")
    }
    Check.suite("Task links — both sides, replacing, conflicts") {
        let (store, root) = fresh()
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["A", "B", "C"] { store.addTask(TaskItem(label: name)) }
        @MainActor func item(_ name: String) -> TaskItem { store.tasks.first { $0.label == name }! }
        @MainActor func links(_ name: String) -> TaskLinks { TaskLinks(of: item(name), among: store.tasks) }
        @MainActor func save(_ links: TaskLinks, on name: String) throws {
            var task = item(name)
            let others = try links.apply(to: &task, among: store.tasks)
            store.update(task); others.forEach(store.update)
        }
        let (a, b, c) = (item("A").id, item("B").id, item("C").id)
        var draft = TaskLinks()
        draft.set(.blocks, b); draft.set(.relatesTo, c)
        try! save(draft, on: "A")
        Check.equal(links("A"), draft, "links read back as they were saved")
        let exported = Exporter.tasksMarkdown(store.tasks)
        Check.expect(exported.contains("Blocks: \(item("B").ticketID)") && exported.contains("Relates to: \(item("C").ticketID)"),
                     "readable export includes blocked and related tasks")
        Check.equal(links("B")[.blockedBy], [a], "the blocked task shows its blocker")
        Check.equal(links("C")[.relatesTo], [a], "a relation shows on the other task")
        var fromC = links("C"); fromC.set(.duplicates, a)
        try! save(fromC, on: "C")
        Check.equal(links("A")[.relatesTo], [], "a new relation replaces the old one on both sides")
        Check.equal(links("A")[.duplicatedBy], [c], "the original shows its duplicate")
        let duplicates = Exporter.tasksMarkdown(store.tasks)
        Check.expect(duplicates.contains("Duplicates: \(item("A").ticketID)") && duplicates.contains("Is duplicated by: \(item("C").ticketID)"),
                     "readable export includes both sides of a duplicate")
        for (bad, reason) in [(a, "a self-link"), (UUID(), "a link to a missing task")] {
            var invalid = links("A"); invalid.set(.blocks, bad)
            do { try save(invalid, on: "A"); Check.expect(false, "\(reason) must fail") } catch { Check.expect(true, "\(reason) is rejected") }
        }
        var circular = links("B"); circular.set(.blocks, c)
        try! save(circular, on: "B")
        let before = store.tasks
        var loop = links("C"); loop.set(.blocks, a)
        do { try save(loop, on: "C"); Check.expect(false, "a circular blocker must fail") } catch { Check.equal(store.tasks, before, "a refused link changes nothing") }
        @MainActor func turn(_ from: String, _ kind: TaskLinkKind, _ to: UUID) {
            var task = store.tasks.first { $0.label == from }!, turned = links(from)
            turned.set(kind, to)
            let others = try! turned.apply(to: &task, among: store.tasks)
            store.update([task] + others)
        }
        store.clearPersistenceError()
        turn("B", .blockedBy, c)
        Check.expect(store.persistenceError == nil && links("B")[.blockedBy].contains(c) && links("B")[.blocks].isEmpty, "a blocker can be turned around")
        turn("B", .blocks, c)
        Check.expect(store.persistenceError == nil && store.tasks == before, "and back again")
        var circle = store.tasks.first { $0.id == a }!
        circle.blockedBy = [c]
        var closing = store.tasks.first { $0.id == b }!
        closing.blockedBy = [a]
        store.update([circle, closing])
        Check.expect(store.persistenceError != nil && store.tasks == before, "a real circle across two tasks is refused as a whole")
        store.clearPersistenceError()
        var edited = TaskLinks(); edited.set(.relatesTo, b)
        var original = TaskLinks(); original.set(.relatesTo, c)
        var current = original; current.set(.blocks, a)
        let merged = edited.rebased(from: original, onto: current)
        Check.expect(merged[.relatesTo] == [b] && merged[.blocks] == [a], "saving keeps a link that was added meanwhile")
        var doubled = TaskLinks(); doubled[.blockedBy] = [c]; doubled[.relatesTo] = [c]
        var trimmed = doubled; trimmed[.relatesTo] = []
        Check.equal(trimmed.rebased(from: doubled, onto: doubled)[.relatesTo], [], "removing one of two relations is saved")
        Check.equal(trimmed.rebased(from: doubled, onto: doubled)[.blockedBy], [c], "the other relation stays")
        Check.equal(doubled.linkedTwice(since: trimmed), [c], "a second relation with the same task is found")
        Check.equal(doubled.linkedTwice(since: doubled), [], "two relations from an older library can still be edited")
        store.deleteTask(id: a)
        Check.expect(links("B")[.blockedBy].isEmpty && links("C")[.duplicates].isEmpty, "deleting a task clears its links")
    }
    Check.suite("Task attachments — copies, cleanup, undo, and export") {
        let (store, root) = fresh()
        let outside = root.deletingLastPathComponent().appendingPathComponent("foglio-files-\(UUID())", isDirectory: true)
        defer { for url in [root, outside] { try? FileManager.default.removeItem(at: url) } }
        try! FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let sources = ["Quote.pdf", "Quote [2].txt"].map { outside.appendingPathComponent($0) }
        for source in sources { try! Data(source.lastPathComponent.utf8).write(to: source) }
        @MainActor func exists(_ item: TaskAttachment) -> Bool { FileManager.default.fileExists(atPath: store.attachmentURL(item)!.path) }
        @MainActor func stored() -> Int { (try? FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("attachments").path).count) ?? 0 }

        let files = try! store.copyAttachments(sources)
        Check.equal(files.map(\.name), ["Quote.pdf", "Quote [2].txt"], "original names are kept")
        Check.expect(files.allSatisfy(exists), "files are copied into the library")
        do { _ = try store.copyAttachments([sources[0], outside]); Check.expect(false, "a folder must fail") }
        catch { Check.equal(stored(), 2, "a refused folder leaves no copies behind") }
        let fileLink = outside.appendingPathComponent("Linked.pdf"), folderLink = outside.appendingPathComponent("Linked folder")
        try! FileManager.default.createSymbolicLink(at: fileLink, withDestinationURL: sources[0])
        try! FileManager.default.createSymbolicLink(at: folderLink, withDestinationURL: outside)
        do { _ = try store.copyAttachments([folderLink]); Check.expect(false, "a link to a folder must fail") }
        catch { Check.equal(stored(), 2, "a link to a folder is refused") }
        let linked = try! store.copyAttachments([fileLink])
        let kind = try? store.attachmentURL(linked[0])!.resourceValues(forKeys: [.isRegularFileKey])
        Check.expect(linked[0].name == "Linked.pdf" && kind?.isRegularFile == true, "a link to a file copies the file")
        store.removeUnusedAttachments(linked)

        store.addTask(TaskItem(label: "Order", attachments: files))
        let reopened = Store(root: root); reopened.load()
        Check.equal(reopened.tasks.first?.attachments, files, "attachments are saved with the task")
        store.removeUnusedAttachments(files)
        Check.expect(files.allSatisfy(exists), "files in use are kept")

        var task = store.tasks[0]; task.attachments = [files[0]]; store.update(task)
        store.upsert(Note(title: "Copy", body: "[Quote](\(files[1].path))"))
        store.removeUnusedAttachments(files)
        Check.expect(exists(files[1]), "a file that a note uses is kept")
        store.upsert({ var note = store.notes.first { $0.title == "Copy" }!; note.body = ""; return note }())
        store.removeUnusedAttachments(files)
        Check.expect(exists(files[0]) && !exists(files[1]), "only the removed file is deleted")

        let suite = "FoglioAttachments-\(UUID())", defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let state = AppState(defaults: defaults)
        state.deleteTask(store.tasks[0], in: store)
        Check.expect(exists(files[0]), "a deleted task's files wait for undo")
        store.addTask(state.deletedTask!); state.forgetDeletedTask(in: store)
        Check.expect(exists(files[0]) && store.tasks[0].attachments == [files[0]], "undo brings the files back")

        Check.expect(Exporter.tasksMarkdown(store.tasks).contains("Attachments: [Quote.pdf](\(files[0].path))"), "the readable export links the files")
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("foglio-import-\(UUID())")
        defer { try? FileManager.default.removeItem(at: copy) }
        let imported = Store(root: copy); imported.load(); imported.replaceAll(with: Exporter.archive(from: store))
        Check.equal(imported.attachmentURL(imported.tasks[0].attachments![0]).flatMap { try? Data(contentsOf: $0) }, Data("Quote.pdf".utf8), "an archive carries the files")

        state.deleteTask(store.tasks[0], in: store); state.forgetDeletedTask(in: store)
        Check.expect(!exists(files[0]), "dismissing undo deletes the files")
        Check.expect(store.attachmentURL(TaskAttachment(path: "attachments/../tasks.json", name: "x")) == nil, "a path cannot leave the attachments folder")
    }
    Check.suite("Sample library — valid, complete, and safe to add twice") {
        let (store, root) = fresh()
        defer { try? FileManager.default.removeItem(at: root) }
        store.addTask(TaskItem(label: "Order paper samples", meta: "Mine", project: "Letterpress"))
        try! SampleLibrary.add(to: store)
        Check.expect(store.persistenceError == nil && store.tasks.allSatisfy { !$0.meta.isEmpty }, "every item has a description")
        Check.expect(store.tasks.allSatisfy { (try? TaskRelations.validateParent(of: $0, among: store.tasks)) != nil }, "only stories have sub-items")
        Check.equal(store.tasks.first { $0.label == "Order paper samples" }?.meta, "Mine", "existing text is kept")
        let before = store.tasks
        try! SampleLibrary.add(to: store)
        Check.equal(store.tasks, before, "adding it again changes nothing")
    }
    Check.suite("Task relations — hierarchy, dependencies, cycles, and deletion") {
        let (store, root) = fresh()
        defer { try? FileManager.default.removeItem(at: root) }
        let parent = TaskItem(label: "Release")
        store.addTask(parent)
        let child = TaskItem(label: "Review", parentID: parent.id)
        store.addTask(child)
        Check.equal(child.kind, .subtask, "a task with a parent is a subtask")
        Check.equal(TaskItem(parentID: parent.id, type: .bug).kind, .subBug, "a bug with a parent is a sub-bug")
        Check.equal(TaskItem(type: .bug).kind, .bug, "a bug without one is a bug")
        @MainActor func parentError(_ item: TaskItem) -> TaskRelationError? {
            do { try TaskRelations.validateParent(of: item, among: store.tasks); return nil } catch { return error as? TaskRelationError }
        }
        let story = TaskItem(label: "Story", type: .story)
        store.addTask(story)
        Check.equal(parentError(TaskItem(parentID: story.id, type: .bug)), nil, "a story takes sub-bugs")
        Check.equal(parentError(TaskItem(parentID: story.id, type: .story)), .storyParent, "a story has no parent")
        Check.equal(parentError(TaskItem(parentID: child.id)), .notAParent, "a sub-item has no sub-items")
        Check.equal(parentError(TaskItem(parentID: parent.id)), .notAParent, "a plain task has no sub-items")
        let bug = TaskItem(label: "Bug", type: .bug)
        store.addTask(bug)
        Check.equal(parentError(TaskItem(parentID: bug.id)), .notAParent, "a bug has no sub-items")
        let nested = TaskItem(label: "Older story", parentID: story.id, type: .story)
        store.addTask(nested)
        Check.equal(parentError(TaskItem(parentID: nested.id)), .notAParent, "a nested story from an older library has no sub-items")
        var split = parent; split.setType(.bug)
        Check.equal(parentError(split), .hasSubItems, "a task with sub-items cannot become a bug")
        split.setType(.story)
        Check.equal(parentError(split), nil, "a task with sub-items can become a story")
        let follow = TaskItem(label: "Publish", blockedBy: [child.id])
        store.addTask(follow)
        var invalid = store.tasks.first { $0.id == parent.id }!
        invalid.parentID = child.id
        do { try TaskRelations.validate(invalid, among: store.tasks); Check.expect(false, "parent cycle must fail") }
        catch { Check.expect(true, "parent cycles are rejected") }
        invalid = store.tasks.first { $0.id == child.id }!; invalid.blockedBy = [follow.id]
        do { try TaskRelations.validate(invalid, among: store.tasks); Check.expect(false, "dependency cycle must fail") }
        catch { Check.expect(true, "dependency cycles are rejected") }
        invalid.blockedBy = [child.id]
        do { try TaskRelations.validate(invalid, among: store.tasks); Check.expect(false, "self link must fail") }
        catch { Check.expect(true, "self references are rejected") }
        invalid.blockedBy = [UUID()]
        do { try TaskRelations.validate(invalid, among: store.tasks); Check.expect(false, "missing link must fail") }
        catch { Check.expect(true, "missing tasks are rejected") }
        let reloaded = Store(root: root); reloaded.load()
        Check.equal(reloaded.tasks.first { $0.id == child.id }?.parentID, parent.id, "subtask parent survives restart")
        Check.equal(reloaded.tasks.first { $0.id == follow.id }?.blockedBy, [child.id], "dependencies survive restart")
        store.deleteTask(id: parent.id)
        Check.expect(store.tasks.first { $0.id == child.id }?.parentID == nil, "deleting a parent preserves and detaches its child")
        store.deleteTask(id: child.id)
        Check.equal(store.tasks.first { $0.id == follow.id }?.blockedBy, [], "deleting a blocker clears its links")
    }
    Check.suite("Task types — older data and persistence") {
        let (store, root) = fresh()
        defer { try? FileManager.default.removeItem(at: root) }
        let old = try? JSONDecoder().decode(TaskItem.self, from: JSONSerialization.data(withJSONObject:
            JSONSerialization.jsonObject(with: JSONEncoder().encode(TaskItem(label: "Older"))) as! [String: Any]))
        Check.expect(old != nil && old?.type == nil && old?.taskType == .task, "a task saved without a type is a plain task")
        store.addTask(TaskItem(label: "Crash on save", type: .bug)); store.addTask(TaskItem(label: "Plain"))
        let reloaded = Store(root: root); reloaded.load()
        Check.equal(reloaded.tasks.first { $0.label == "Crash on save" }?.taskType, .bug, "a bug stays a bug after restart")
        Check.expect(reloaded.tasks.first { $0.label == "Plain" }?.type == nil, "types are not written into tasks that have none")
        var plain = TaskItem(label: "Older"); plain.setType(.task)
        Check.expect(plain.type == nil, "saving an older task unchanged leaves its type out")
        plain.setType(.story); plain.setType(.task)
        Check.equal(plain.type, .task, "changing the type and back is saved")
        let text = Exporter.tasksMarkdown(reloaded.tasks)
        Check.expect(text.contains("Type: Bug") && !text.contains("Type: Task"), "the export names stories and bugs")
    }
    Check.suite("Ticket allocation — persistence failure") {
        let (store, root) = fresh()
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("task-workspace.json"), last = store.statuses.count - 1
        Check.expect(store.failure { try store.updateStatus(id: "todo", position: last) } == nil, "a saved column move reports nothing")
        Check.expect(store.failure { try store.updateStatus(id: "todo", position: 99) } != nil, "an invalid column move reports why")
        try! FileManager.default.removeItem(at: path)
        try! FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        store.addTask(TaskItem(label: "Should not appear"))
        Check.equal(store.tasks.count, 0, "a failed reservation cannot create an unpersisted ticket")
        Check.expect(store.persistenceError != nil, "allocation failures are visible")
        Check.expect(store.failure { try store.updateStatus(id: "todo", position: 0) } != nil, "a column move that cannot be saved reports why")
    }
    Check.suite("Task properties — search and ordering") {
        let older = TaskItem(label: "Older", createdAt: Date(timeIntervalSince1970: 1), priority: .urgent, project: "Studio", labels: ["Backend"], dueDate: Date(timeIntervalSince1970: 20))
        let newer = TaskItem(label: "Newer", createdAt: Date(timeIntervalSince1970: 2))
        Check.equal(TaskListQuery.filtered([older, newer], status: .all, list: nil, search: "backend").map(\.id), [older.id], "labels are searchable")
        Check.equal(TaskListQuery.filtered([older, newer], status: .all, list: nil, search: "studio").map(\.id), [older.id], "projects are searchable")
        Check.equal(TaskSort.priority.ordered([newer, older]).first?.id, older.id, "urgent work sorts above unset priority")
        Check.equal(TaskSort.dueDate.ordered([newer, older]).first?.id, older.id, "dated work sorts above undated work")
        Check.equal(TaskSort.oldest.ordered([newer, older]).first?.id, older.id, "oldest ordering is available")
    }
}

/// Only a team's server has canceled statuses, but an imported team library brings them along.
@MainActor
func canceledStatusTests() {
    Check.suite("Canceled work — closed, and never offered in Personal") {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("foglio-canceled-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = Store(root: root); store.load()
        Check.equal(TaskBoardStatus.starters.map(\.id), ["backlog", "todo", "in_progress", "done"], "a new library still has four statuses")
        let saved = String(decoding: try! Data(contentsOf: root.appendingPathComponent("task-workspace.json")), as: UTF8.self)
        Check.expect(!saved.contains("canceled") && !saved.contains("color"), "and its file has nothing new")
        let before = store.taskWorkspace
        Check.expect(store.failure { _ = try store.addStatus(name: "Canceled", category: .canceled) } != nil && store.taskWorkspace == before,
                     "a canceled status cannot be added")

        var workspace = TaskWorkspace()
        workspace.statuses.append(TaskBoardStatus(id: "no", name: "Not planned", category: .canceled))
        let dropped = TaskItem(label: "Dropped", dueDate: Date(timeIntervalSince1970: 100)), waiting = TaskItem(label: "Waiting", blockedBy: [dropped.id])
        store.replaceAll(with: Archive(tasks: [dropped, waiting], taskWorkspace: workspace))
        store.setStatus(taskId: dropped.id, statusID: "no")
        @MainActor func current() -> TaskItem { store.tasks.first { $0.id == dropped.id }! }
        Check.expect(current().done && current().completedAt == nil && store.status(for: current()).id == "no", "canceled work is closed but was not completed")
        Check.equal(TaskListQuery.counts(store.tasks, list: nil, search: "")[.open], 1, "it is not counted as open work")
        let today = TodaySummary(tasks: store.tasks, category: { store.status(for: $0).category })
        Check.expect(today.overdue == 0 && today.focus.isEmpty, "nor as overdue")
        Check.expect(Exporter.tasksMarkdown(store.tasks, statuses: store.statuses).contains("Dropped _(Not planned)_"), "the readable export says that it was canceled")
        let reloaded = Store(root: root); reloaded.load()
        Check.equal(reloaded.status(for: reloaded.tasks.first { $0.id == dropped.id }!).id, "no", "it survives a relaunch")
        store.setDone(taskId: dropped.id, done: true)
        Check.expect(store.status(for: current()).id == "done" && current().completedAt != nil, "it can still be completed")
        store.setStatus(taskId: dropped.id, statusID: "no"); store.setDone(taskId: dropped.id, done: false)
        Check.expect(store.status(for: current()).id == "todo" && !current().done, "or reopened")
        store.setStatus(taskId: dropped.id, statusID: "no")
        try! store.deleteStatus(id: "no", movingTasksTo: TaskWorkflow.canceled.builtInID)
        Check.equal(store.status(for: current()).id, "done", "its status can be deleted, and Done is suggested for the tasks")
    }
}

/// The editor saves every field, but the column is only the task's own when someone chose it.
@MainActor
func waitingStatusTests() {
    Check.suite("Team task whose status has not loaded") {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("foglio-waiting-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        try! FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        try! encoder.encode([TaskItem(label: "Search", workflow: .inProgress, statusID: "qa")]).write(to: root.appendingPathComponent("tasks.json"))
        let store = Store(root: root, teamKey: "PLAT"); store.load()
        Check.expect(store.statuses == TaskBoardStatus.starters && store.status(for: store.tasks[0]).id == "in_progress", "it shows in the built-in column of the same kind, and no column is made up for it")
        openAndSave(store.tasks[0], in: store)
        Check.equal(store.tasks[0].statusID, "qa", "saving it in the editor keeps its real status")
        store.setStatus(taskId: store.tasks[0].id, statusID: "todo")
        Check.equal(store.tasks[0].statusID, "todo", "choosing another column moves it")
        openAndSave(store.tasks[0], in: store) { store.setStatus(taskId: store.tasks[0].id, statusID: "done") }
        Check.equal(store.tasks[0].statusID, "done", "a drag on the board while the task is open is not undone")
    }
}

/// Opens the real editor and presses its save shortcut.
@MainActor
func openAndSave(_ task: TaskItem, in store: Store, before: () -> Void = {}) {
    var saved = false
    let host = NSHostingView(rootView: TaskDetailEditor(task: task, isNew: false, store: store, theme: .light, onClose: { saved = true }, onDelete: {}))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700), styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false; window.contentView = host
    host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    before()
    let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .shift], timestamp: 0, windowNumber: window.windowNumber,
                               context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
    _ = window.performKeyEquivalent(with: key)
    RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    Check.expect(saved, "the editor saves")
    window.contentView = nil; window.close()
    RunLoop.main.run(until: Date().addingTimeInterval(0.1))
}
