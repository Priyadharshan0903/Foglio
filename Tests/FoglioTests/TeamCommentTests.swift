#if FOGLIO_DEV
import Foundation
@testable import FoglioCore

/// The rules of the Go server that comments depend on. The same scenarios also run against
/// the real server when `FOGLIO_TEST_API_PORT` is set.
final class FakeCommentServer {
    fileprivate var list: [[String: Any]] = []
    fileprivate var operations: [UUID: UUID] = [:]
    fileprivate var used: Set<UUID> = []
    /// Tasks that are in the trash.
    var hidden: Set<UUID> = []
    var managers: Set<UUID> = []
    private var second = 0

    fileprivate func now() -> String { second += 1; return Date(timeIntervalSince1970: 1_790_000_000 + Double(second) * 2_400).formatted(.iso8601) }
    fileprivate func index(_ id: UUID) throws -> Int {
        guard let index = list.firstIndex(where: { $0["id"] as! String == id.uuidString }) else { throw refusal(404) }
        return index
    }
    fileprivate func refusal(_ status: Int) -> WorkspaceError { WorkspaceError(inputRejected: status == 400, status: status, message: "Refused (\(status)).") }
    fileprivate func decode<T: Decodable>(_ value: Any) throws -> T {
        try TeamChanges.decoder.decode(T.self, from: JSONSerialization.data(withJSONObject: value))
    }
    fileprivate func replies(to id: String) -> Bool { list.contains { $0["parentId"] as? String == id } }
    func add(_ body: String, by author: UUID, on task: UUID, to parent: UUID? = nil) -> UUID {
        let id = UUID()
        list.append(comment(id, body, author, task, parent))
        return id
    }
    fileprivate func comment(_ id: UUID, _ body: String, _ author: UUID, _ task: UUID, _ parent: UUID?) -> [String: Any] {
        used.insert(id)
        return ["id": id.uuidString, "taskId": task.uuidString, "parentId": parent?.uuidString ?? NSNull(), "authorId": author.uuidString, "body": body,
                "createdAt": now(), "editedAt": NSNull(), "resolvedAt": NSNull(), "deletedAt": NSNull()]
    }
}

/// One person's connection, which can drop before or after the server has saved. After a
/// lost response it stays down.
final class FakeCommentAPI: TaskCommentAPI {
    let server: FakeCommentServer?, me: UUID
    let real: TaskCommentAPI?
    var offline = false, loseNextResponse = false
    var pageSize = 100
    var reads = 0, writes = 0
    var beforeWrite: (() async -> Void)?, afterRead: (() async -> Void)?
    init(_ server: FakeCommentServer, me: UUID) { self.server = server; self.me = me; real = nil }
    init(_ real: TaskCommentAPI) { self.real = real; server = nil; me = UUID() }

    private func write<T>(_ body: () async throws -> T) async throws -> T {
        if offline { throw URLError(.cannotConnectToHost) }
        if let beforeWrite { self.beforeWrite = nil; await beforeWrite() }
        writes += 1
        let result = try await body()
        if loseNextResponse { (loseNextResponse, offline) = (false, true); throw URLError(.networkConnectionLost) }
        return result
    }

    func comments(team: UUID, task: UUID, after: UUID?) async throws -> TaskCommentPage {
        if offline { throw URLError(.cannotConnectToHost) }
        reads += 1
        let page: TaskCommentPage
        if let real { page = try await real.comments(team: team, task: task, after: after) } else {
            guard !server!.hidden.contains(task) else { throw server!.refusal(404) }
            let start = try after.map { try server!.index($0) + 1 } ?? 0
            let rest = server!.list.dropFirst(start).filter { $0["taskId"] as! String == task.uuidString }
            page = try server!.decode(["comments": Array(rest.prefix(pageSize)), "hasMore": rest.count > pageSize])
        }
        if let afterRead { self.afterRead = nil; await afterRead() }
        return page
    }

    func addComment(team: UUID, task: UUID, id: UUID, operation: UUID, parent: UUID?, body: String) async throws -> TaskComment {
        try await write {
            if let real { return try await real.addComment(team: team, task: task, id: id, operation: operation, parent: parent, body: body) }
            let server = server!
            if let item = server.operations[operation] {
                guard item == id else { throw server.refusal(409) }
                return try server.decode(server.list[server.index(id)])
            }
            guard !server.used.contains(id) else { throw server.refusal(409) }
            guard !server.hidden.contains(task) else { throw server.refusal(404) }
            if let parent {
                guard let index = try? server.index(parent), server.list[index]["parentId"] is NSNull else { throw server.refusal(400) }
            }
            guard body.unicodeScalars.count <= 20_000, !body.allSatisfy(\.isWhitespace) else { throw server.refusal(400) }
            server.list.append(server.comment(id, body, me, task, parent))
            server.operations[operation] = id
            return try server.decode(server.list[server.index(id)])
        }
    }

    func editComment(team: UUID, id: UUID, body: String) async throws -> TaskComment {
        try await write {
            if let real { return try await real.editComment(team: team, id: id, body: body) }
            let server = server!, index = try server.index(id)
            guard server.list[index]["deletedAt"] is NSNull else { throw server.refusal(404) }
            guard server.list[index]["authorId"] as? String == me.uuidString else { throw server.refusal(403) }
            if server.list[index]["body"] as! String != body { server.list[index]["editedAt"] = server.now() }
            server.list[index]["body"] = body
            return try server.decode(server.list[index])
        }
    }

    func resolveComment(team: UUID, id: UUID, _ resolved: Bool) async throws -> TaskComment {
        try await write {
            if let real { return try await real.resolveComment(team: team, id: id, resolved) }
            let server = server!, index = try server.index(id)
            guard server.list[index]["parentId"] is NSNull || !resolved else { throw server.refusal(400) }
            server.list[index]["resolvedAt"] = resolved ? server.now() : NSNull()
            return try server.decode(server.list[index])
        }
    }

    func deleteComment(team: UUID, id: UUID) async throws {
        try await write {
            if let real { return try await real.deleteComment(team: team, id: id) }
            let server = server!, index = try server.index(id), comment = server.list[index]
            guard comment["deletedAt"] is NSNull else { throw server.refusal(404) }
            guard comment["authorId"] as? String == me.uuidString || server.managers.contains(me) else { throw server.refusal(403) }
            if server.replies(to: id.uuidString) {
                (server.list[index]["body"], server.list[index]["deletedAt"]) = ("", server.now())
                return
            }
            server.list.remove(at: index)
            if let parent = comment["parentId"] as? String, !server.replies(to: parent) {
                server.list.removeAll { $0["id"] as! String == parent && !($0["deletedAt"] is NSNull) }
            }
        }
    }
}

@MainActor
private final class Commenter {
    let folder: URL, team: UUID, task: UUID, api: FakeCommentAPI
    private(set) var comments: TeamComments
    var new: TeamComments.Place { .new(task: task) }
    init(_ folder: URL, team: UUID, task: UUID, _ api: FakeCommentAPI) {
        try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        self.folder = folder; self.team = team; self.task = task; self.api = api
        comments = TeamComments(team: team, folder: folder, api: api)
        comments.opened(task)
    }
    func relaunch() {
        comments.stop()
        comments = TeamComments(team: team, folder: folder, api: api)
        comments.opened(task)
    }
    func post(_ text: String, _ place: TeamComments.Place? = nil) async {
        comments.type(text, at: place ?? new, on: task)
        await comments.post(place ?? new)
    }
    /// Each thread as its first comment and the replies to it.
    var shown: [[String]] { (comments.threads(on: task) ?? []).map { [$0.first.body] + $0.replies.map(\.body) } }
    var first: TaskComment { comments.threads(on: task)![0].first }
    var savesDrafts: Bool { FileManager.default.fileExists(atPath: folder.appendingPathComponent("comment-drafts.json").path) }
}

@MainActor
func teamCommentTests() async {
    let server = FakeCommentServer(), maya = UUID(), ben = UUID(), team = UUID(), task = UUID()
    server.managers = [maya]
    await commentScenarios("in-memory server", team: team, task: task, first: FakeCommentAPI(server, me: maya), second: FakeCommentAPI(server, me: ben))

    Check.suite("Comments that arrive while something changes") {}
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("FoglioCommentRaces-\(UUID())")
    defer { try? FileManager.default.removeItem(at: folder) }
    let other = UUID(), a = Commenter(folder.appendingPathComponent("a"), team: team, task: other, FakeCommentAPI(server, me: maya))
    let ids = (1...7).map { server.add("Comment \($0)", by: ben, on: other) }
    a.api.pageSize = 3
    let reader = FakeCommentAPI(server, me: ben)
    a.api.afterRead = { try? await reader.deleteComment(team: team, id: ids[2]) }
    await a.comments.refresh()
    Check.equal(a.shown.map { $0[0] }, [1, 2, 4, 5, 6, 7].map { "Comment \($0)" }, "every page is read, also when the comment between two pages is deleted")
    a.api.pageSize = 100
    a.api.afterRead = { await a.post("Mine") }
    await a.comments.refresh()
    Check.equal(a.shown.last, ["Mine"], "a list that was read before a comment was posted does not hide it")
    let reads = a.api.reads
    a.comments.closed(other)
    await a.comments.refresh()
    Check.equal(a.api.reads, reads, "only an open task is read again")
    a.comments.opened(other); a.comments.opened(other); a.comments.closed(other)
    await a.comments.refresh()
    Check.expect(a.api.reads > reads, "a task that was opened again before it finished closing still updates")

    server.hidden = [other]
    await a.comments.refresh()
    Check.expect(a.comments.problem(on: other) == "Refused (404)." && a.shown.count == 7, "a task that was deleted says so and keeps what is shown")
    server.hidden = []
    await a.comments.refresh()
    Check.expect(a.comments.problem(on: other) == nil, "and recovers when it is restored")

    a.comments.type("Written before switching teams", at: a.new, on: other)
    a.api.beforeWrite = { a.comments.stop() }
    await a.comments.post(a.new)
    a.relaunch()
    Check.equal(a.comments.text(at: a.new), "Written before switching teams", "an answer that arrives after switching teams changes nothing here")
    await a.comments.refresh()
    Check.expect(a.comments.text(at: a.new).isEmpty && a.shown.count == 8, "and the comment is recognized the next time")

    let orphan = try! TeamChanges.decoder.decode(TaskCommentPage.self, from: Data(#"{"comments":[{"id":"\#(UUID())","taskId":"\#(other)","parentId":null,"authorId":null,"body":"Hello","createdAt":"2026-12-24T09:30:00.123456Z","editedAt":null,"resolvedAt":null,"deletedAt":null}],"hasMore":false}"#.utf8))
    Check.expect(orphan.comments[0].authorId == nil, "a comment by a deleted account can be read")
}

/// Also called with two devices on a disposable server. The first person is the owner.
@MainActor
func commentScenarios(_ name: String, team: UUID, task: UUID, first: FakeCommentAPI, second: FakeCommentAPI) async {
    Check.suite("Comments — \(name)") {}
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("FoglioComments-\(UUID())")
    defer { try? FileManager.default.removeItem(at: folder) }
    let a = Commenter(folder.appendingPathComponent("a"), team: team, task: task, first), b = Commenter(folder.appendingPathComponent("b"), team: team, task: task, second)
    func settle() async { await a.comments.refresh(); await b.comments.refresh() }
    var agree: Bool { a.comments.threads(on: task) == b.comments.threads(on: task) }

    Check.expect(a.comments.threads(on: task) == nil, "nothing is shown as empty before the server has answered")
    let text = "**Ready** for a look?\n\n- [ ] Ünïcode 🚀\n\n```\n  code\n```"
    await a.post("\n" + text + "\n")
    await b.comments.refresh()
    Check.expect(b.shown == [[text]] && agree && a.comments.drafts.isEmpty && !a.savesDrafts && a.comments.posted == 1, "a comment reaches a teammate with its Markdown")
    let root = a.first
    b.comments.start(.reply(to: root.id), on: task)
    await b.post("Looks good", .reply(to: root.id))
    await settle()
    Check.expect(a.shown == [[text, "Looks good"]] && agree && a.comments.count(on: task) == 2, "a reply shows under its comment")
    let reply = a.comments.threads(on: task)![0].replies[0]
    await a.post("Too deep", .reply(to: reply.id))
    Check.expect(a.comments.draftProblems[.reply(to: reply.id)] != nil && a.comments.text(at: .reply(to: reply.id)) == "Too deep" && a.shown == [[text, "Looks good"]],
                 "a refused comment is explained and its text stays")
    a.comments.cancel(.reply(to: reply.id))

    a.api.loseNextResponse = true
    await a.post("Posted once")
    Check.expect(a.comments.draftProblems[a.new] != nil && a.comments.text(at: a.new) == "Posted once", "a lost response is explained")
    a.relaunch()
    a.api.offline = false
    await a.comments.post(a.new); await settle()
    Check.expect(b.shown == [[text, "Looks good"], ["Posted once"]] && a.comments.drafts.isEmpty && agree, "trying again after a relaunch does not post twice")
    a.api.loseNextResponse = true
    await a.post("Seen again")
    a.api.offline = false
    await a.comments.refresh()
    Check.expect(a.shown.last == ["Seen again"] && a.comments.drafts.isEmpty && a.comments.draftProblems.isEmpty, "a comment that did arrive clears its text when it is seen")
    a.api.loseNextResponse = true
    await a.post("First words")
    a.api.offline = false
    await a.post("First words, and more"); await settle()
    Check.expect(b.shown.count == 4 && b.shown.last == ["First words, and more"] && agree, "text that changed before the retry replaces the comment that did arrive")
    a.api.loseNextResponse = true
    await a.post("Said")
    a.comments.type(" ", at: a.new, on: task)
    a.api.offline = false
    await a.post("Something else"); await settle()
    Check.equal(b.shown.suffix(2).map { $0[0] }, ["Said", "Something else"], "text typed after clearing the field is another comment")

    a.api.offline = true
    await a.post("Written offline")
    Check.expect(a.comments.draftProblems[a.new]?.contains("reach the server") == true && a.shown.count == 6, "posting offline is explained, and the comments stay")
    a.comments.closed(task); a.comments.opened(task)
    Check.equal(a.comments.text(at: a.new), "Written offline", "the text is still there when the task opens again")
    a.relaunch()
    Check.equal(a.comments.text(at: a.new), "Written offline", "and after a relaunch")
    a.api.offline = false
    await a.comments.post(a.new); await settle()
    Check.expect(b.shown.last == ["Written offline"] && a.comments.draftProblems.isEmpty && !a.savesDrafts, "trying again posts it")


    await b.comments.resolve(b.first, true); await settle()
    Check.expect(a.first.resolvedAt != nil && agree, "anyone resolves a thread")
    await a.comments.resolve(a.first, false); await settle()
    Check.expect(b.first.resolvedAt == nil && agree, "and reopens it")

    let edit = TeamComments.Place.edit(root.id)
    a.comments.start(edit, on: task, with: root.body)
    a.comments.closed(task); a.comments.opened(task)
    Check.expect(a.comments.drafts[edit] == nil, "an edit without changes ends when the task closes")
    a.comments.start(edit, on: task, with: root.body)
    a.api.loseNextResponse = true
    await a.post("Ready", edit)
    a.comments.closed(task); a.comments.opened(task)
    Check.equal(a.comments.text(at: edit), "Ready", "an edit that failed stays open with its text")
    a.api.offline = false
    await a.comments.post(edit); await settle()
    Check.expect(b.first.body == "Ready" && b.first.editedAt != nil && a.comments.drafts[edit] == nil && agree, "the author edits a comment")
    await b.post("Not mine", edit)
    Check.expect(b.comments.draftProblems[edit] != nil && b.first.body == "Ready", "nobody else can")
    b.comments.cancel(edit)

    await b.comments.delete(b.first)
    Check.expect(b.comments.problem(on: task) != nil && b.first.deletedAt == nil, "a member cannot delete another person's comment, and is told")
    await b.comments.refresh()
    Check.expect(b.comments.problem(on: task) != nil, "the reason stays until the next try")
    b.comments.type("Half a reply", at: .reply(to: root.id), on: task)
    a.comments.type("Half an edit", at: edit, on: task)
    await a.comments.delete(a.first); await settle()
    Check.expect(a.first.deletedAt != nil && a.first.body.isEmpty && a.shown[0] == ["", "Looks good"] && agree, "a deleted comment with replies keeps its place")
    Check.equal(a.comments.text(at: a.new), "Half an edit", "text for a comment that was deleted moves to a new comment")
    Check.expect(b.comments.text(at: .reply(to: root.id)) == "Half a reply" && a.comments.draftProblems[a.new] != nil, "a thread that stays can still be answered")
    a.comments.cancel(a.new)
    b.comments.type("My own", at: b.new, on: task)
    await a.comments.delete(a.comments.threads(on: task)![0].replies[0]); await settle()
    Check.expect(!a.shown.contains(["", "Looks good"]) && a.shown[0] == ["Posted once"] && agree, "an owner deletes the last reply, and the empty thread goes with it")
    Check.equal(b.comments.text(at: b.new), "My own\n\nHalf a reply", "a reply whose thread is gone joins the text that was there")
    b.comments.cancel(b.new)
    let gone = a.first
    await a.comments.delete(gone); await b.comments.delete(gone)
    Check.expect(b.comments.problem(on: task) == nil && !b.shown.contains(["Posted once"]), "deleting a comment that is already gone is not a problem")

    a.comments.type(" ", at: a.new, on: task)
    Check.expect(a.comments.text(at: a.new) == " " && !a.savesDrafts, "a space that starts a comment is not taken away, or saved")
    let writes = a.api.writes
    await a.post(" \n ")
    await a.post(String(repeating: "x", count: 20_001))
    Check.expect(a.api.writes == writes && a.comments.draftProblems[a.new]?.contains(20_000.formatted()) == true,
                 "blank and overlong comments are not sent")
    await a.post(String(repeating: "é", count: 20_000)); await settle()
    Check.expect(b.shown.last?[0].count == 20_000 && agree, "the longest comment is sent")
}
#endif
