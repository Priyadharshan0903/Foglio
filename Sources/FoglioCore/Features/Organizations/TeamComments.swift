#if FOGLIO_DEV
import Foundation
import Observation

/// The comments on one team's tasks, and what the person has typed but not posted.
/// Comments are read from the server for open tasks. Only the unposted text is saved here.
@Observable @MainActor
final class TeamComments {
    enum Place: Codable, Hashable { case new(task: UUID), reply(to: UUID), edit(UUID) }

    struct Draft: Codable, Equatable {
        /// Kept for a retry, so a comment whose response was lost is not posted twice.
        var id = UUID()
        var operation = UUID()
        let place: Place
        let task: UUID
        var text = ""
        /// What the text was when the person started.
        var original = ""

        var isBlank: Bool { text.allSatisfy(\.isWhitespace) }
        var isUntouched: Bool { isBlank || text == original }
        /// Blank lines around the text say nothing. Spaces can be the indent of a code line.
        var body: String { text.trimmingCharacters(in: .newlines) }
    }

    struct Thread: Identifiable, Equatable {
        let first: TaskComment
        let replies: [TaskComment]
        var id: UUID { first.id }
    }

    private let team: UUID
    private let api: TaskCommentAPI
    private let url: URL
    /// By task. Missing until the server has answered.
    private var lists: [UUID: [TaskComment]] = [:]
    private(set) var drafts: [Place: Draft] = [:]
    private var loadProblems: [UUID: String] = [:]
    /// Why a comment could not be deleted, resolved or reopened. Stays until the next try.
    private var changeProblems: [UUID: String] = [:]
    private(set) var draftProblems: [Place: String] = [:]
    private(set) var posting: Set<Place> = []
    /// Comments being deleted, resolved or reopened.
    private(set) var changing: Set<UUID> = []
    /// Counts what this person posted, because posting makes them follow the task.
    private(set) var posted = 0
    @ObservationIgnored private var open: [UUID: Int] = [:]
    @ObservationIgnored private var loading: Set<UUID> = []
    /// Counts changes made here. A list that was read during one may be from before it.
    @ObservationIgnored private var version = 0
    @ObservationIgnored private var writes = 0
    @ObservationIgnored private var stopped = false

    init(team: UUID, folder: URL, api: TaskCommentAPI) {
        self.team = team; self.api = api
        url = folder.appendingPathComponent("comment-drafts.json")
        let saved = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([Draft].self, from: $0) } ?? []
        drafts = Dictionary(saved.map { ($0.place, $0) }) { $1 }
    }

    /// Another object may now own the drafts file, so an answer still on its way must not change it.
    func stop() { stopped = true }

    // MARK: - Reading

    /// `nil` until the server has answered. A reply always has its first comment, but one
    /// without is shown on its own rather than hidden.
    func threads(on task: UUID) -> [Thread]? {
        guard let list = lists[task] else { return nil }
        let ids = Set(list.map(\.id)), replies = Dictionary(grouping: list) { $0.parentId }
        return list.filter { $0.parentId.map(ids.contains) != true }.map { Thread(first: $0, replies: replies[$0.id] ?? []) }
    }

    func problem(on task: UUID) -> String? { changeProblems[task] ?? loadProblems[task] }

    func authors(on task: UUID) -> Set<UUID> { Set((lists[task] ?? []).compactMap(\.authorId)) }

    func count(on task: UUID) -> Int { lists[task]?.count { $0.deletedAt == nil } ?? 0 }

    /// A task can be opened again before its last editor has finished closing.
    func opened(_ task: UUID) { open[task, default: 0] += 1 }

    func closed(_ task: UUID) {
        open[task] = open[task].flatMap { $0 > 1 ? $0 - 1 : nil }
        guard open[task] == nil else { return }
        changeProblems[task] = nil
        for draft in drafts.values where draft.task == task && draft.isUntouched && !posting.contains(draft.place) { cancel(draft.place) }
    }

    /// Called after each team sync. The change feed does not repeat the comments of a task
    /// that comes back from the trash, so the whole list is read again.
    func refresh() async {
        for task in open.keys { await load(task) }
    }

    func load(_ task: UUID) async {
        guard !stopped, loading.insert(task).inserted else { return }
        defer { loading.remove(task) }
        do {
            var before: Int
            var list: [TaskComment]
            repeat {
                before = version
                list = try await read(task)
                // A change still on its way loads the list again when it ends.
                guard !stopped, writes == 0 else { return }
            } while before != version
            if lists[task] != list { lists[task] = list }
            if loadProblems[task] != nil { loadProblems[task] = nil }
            settleDrafts(on: task, list)
        } catch {
            // The sidebar says when the server cannot be reached, so a list that is shown stays as it is.
            guard !stopped, lists[task] == nil || error is WorkspaceError else { return }
            loadProblems[task] = WorkspaceSession.explain(error)
        }
    }

    private func read(_ task: UUID) async throws -> [TaskComment] {
        var list: [TaskComment] = [], restarts = 0
        while true {
            do {
                let page = try await api.comments(team: team, task: task, after: list.last?.id)
                list += page.comments
                if !page.hasMore || page.comments.isEmpty { return list }
            } catch let error as WorkspaceError where error.status == 404 && !list.isEmpty && restarts < 3 {
                // The comment that the next page starts after was just deleted.
                (list, restarts) = ([], restarts + 1)
            }
        }
    }

    // MARK: - Drafts

    func text(at place: Place) -> String { drafts[place]?.text ?? "" }

    func start(_ place: Place, on task: UUID, with text: String = "") {
        guard drafts[place] == nil else { return }
        drafts[place] = Draft(place: place, task: task, text: text, original: text)
        save()
    }

    func type(_ text: String, at place: Place, on task: UUID) {
        var draft = drafts[place] ?? Draft(place: place, task: task)
        guard draft.text != text else { return }
        draft.text = text
        // Whatever is typed next is another comment.
        if draft.isBlank { (draft.id, draft.operation) = (UUID(), UUID()) }
        drafts[place] = text.isEmpty && place == .new(task: task) ? nil : draft
        save()
    }

    func cancel(_ place: Place) {
        (drafts[place], draftProblems[place]) = (nil, nil)
        save()
    }

    private func settleDrafts(on task: UUID, _ list: [TaskComment]) {
        for draft in drafts.values where draft.task == task && !posting.contains(draft.place) {
            // It was posted, but the response was lost.
            if list.contains(where: { $0.id == draft.id && $0.body == draft.body }) { cancel(draft.place); continue }
            let subject: UUID? = switch draft.place {
            case .new: nil
            case .reply(let id), .edit(let id): id
            }
            guard let subject else { continue }
            let comment = list.first { $0.id == subject }, editing = draft.place == .edit(subject)
            guard comment == nil || (editing && comment?.deletedAt != nil) else { continue }
            // Its comment is gone, and the text would go with it.
            cancel(draft.place)
            guard !draft.isUntouched else { continue }
            let new = Place.new(task: task)
            type([text(at: new), draft.text].filter { !$0.allSatisfy(\.isWhitespace) }.joined(separator: "\n\n"), at: new, on: task)
            draftProblems[new] = "The comment \(editing ? "you were editing" : "you replied to") was deleted. Your text is here."
        }
    }

    private func save() {
        guard !stopped else { return }
        let kept = drafts.values.filter { !$0.isUntouched }
        if kept.isEmpty { try? FileManager.default.removeItem(at: url) } else { try? JSONEncoder().encode(kept).write(to: url, options: .atomic) }
    }

    // MARK: - Writing

    func post(_ place: Place) async {
        guard let draft = drafts[place], !draft.isBlank, !posting.contains(place), !stopped else { return }
        let body = draft.body
        guard body.unicodeScalars.count <= TaskComment.longestBody else {
            draftProblems[place] = "Keep a comment within \(TaskComment.longestBody.formatted()) characters."
            return
        }
        posting.insert(place)
        draftProblems[place] = nil
        await write(on: draft.task) {
            switch place {
            case .edit(let id): return try await api.editComment(team: team, id: id, body: body)
            case .new, .reply:
                let parent: UUID? = if case .reply(let id) = place { id } else { nil }
                let saved = try await api.addComment(team: team, task: draft.task, id: draft.id, operation: draft.operation, parent: parent, body: body)
                // An earlier try did arrive, and the text has changed since.
                return saved.body == body ? saved : try await api.editComment(team: team, id: draft.id, body: body)
            }
        } then: { error in
            posting.remove(place)
            guard let error else {
                if drafts[place]?.text == draft.text { cancel(place) }
                if case .edit = place {} else { posted += 1 }
                return
            }
            // The server does not take the ID of a deleted comment again.
            if [404, 409].contains((error as? WorkspaceError)?.status) {
                drafts[place]?.id = UUID()
                drafts[place]?.operation = UUID()
            }
            draftProblems[place] = WorkspaceSession.explain(error)
            save()
        }
    }

    func resolve(_ comment: TaskComment, _ resolved: Bool) async {
        await change(comment) { try await self.api.resolveComment(team: self.team, id: comment.id, resolved) }
    }

    func delete(_ comment: TaskComment) async {
        await change(comment) {
            do { try await self.api.deleteComment(team: self.team, id: comment.id) } catch let error as WorkspaceError where error.status == 404 {}
            return nil
        }
    }

    private func change(_ comment: TaskComment, _ send: () async throws -> TaskComment?) async {
        guard !stopped, changing.insert(comment.id).inserted else { return }
        await write(on: comment.taskId, send) { error in
            changing.remove(comment.id)
            changeProblems[comment.taskId] = error.map(WorkspaceSession.explain)
        }
    }

    private func write(on task: UUID, _ send: () async throws -> TaskComment?, then finish: (Error?) -> Void) async {
        writes += 1
        var failure: Error?
        do {
            if let saved = try await send(), !stopped, var list = lists[task] {
                if let index = list.firstIndex(where: { $0.id == saved.id }) { list[index] = saved } else { list.append(saved) }
                lists[task] = list
            }
        } catch { failure = error }
        writes -= 1
        version += 1
        guard !stopped else { return }
        finish(failure)
        await load(task)
    }
}
#endif
