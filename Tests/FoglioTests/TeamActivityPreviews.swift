#if FOGLIO_DEV
import SwiftUI
@testable import FoglioCore

/// A discussion between fictional people, on its own and inside the task's editor.
@MainActor
func renderCommentPreviews(_ task: TaskItem, session: WorkspaceSession, api: FixtureWorkspaceAPI,
                           render: (_ name: String, _ width: CGFloat, _ height: CGFloat, _ content: AnyView) -> Void) {
    let store = session.store, comments = session.comments!, server = api.commentServer, author = FakeCommentAPI(server, me: api.me)
    let maya = store.people[0], ben = store.people[1], amber = store.people[3]
    func wait(_ work: @escaping () async -> Void) {
        var ready = false
        Task { await work(); ready = true }
        while !ready { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }
    precondition(maya.id == api.me)
    let done = server.add("Should the search also find people who left?", by: amber.id, on: task.id)
    _ = server.add("No, only people on the team.", by: maya.id, on: task.id, to: done)
    let question = server.add("The endpoint is ready. It matches **names and emails**, so the field can use it as is:\n\n```\nGET /members?query=ben\n```\n\n- [x] Match any part of a name\n- [ ] Sort people on this team first", by: ben.id, on: task.id)
    _ = server.add("Nice. I’ll connect the field today.", by: maya.id, on: task.id, to: question)
    _ = server.add("See https://north.example/search for the design.", by: amber.id, on: task.id, to: question)
    let removed = server.add("Removed", by: amber.id, on: task.id)
    _ = server.add("Moved to its own task.", by: UUID(), on: task.id, to: removed)
    let mine = server.add("Tested with 40 people.", by: maya.id, on: task.id)
    wait {
        _ = try? await author.resolveComment(team: UUID(), id: done, true)
        try? await FakeCommentAPI(server, me: amber.id).deleteComment(team: UUID(), id: removed)
        await comments.load(task.id)
    }
    func section(_ width: CGFloat, _ mode: ThemeMode) -> AnyView {
        AnyView(CommentsSection(taskID: task.id, store: store, session: session, comments: comments)
            .padding(24).frame(width: width, alignment: .top).frame(maxHeight: .infinity, alignment: .top)
            .environment(\.theme, mode.theme).background(mode.theme.raised).preferredColorScheme(mode.theme.isDark ? .dark : .light))
    }
    for mode in [ThemeMode.dark, .light] {
        for (name, width) in [("", CGFloat(720)), ("-narrow", 380)] { render("comments\(name)-" + mode.rawValue, width, 860, section(width, mode)) }
        for (name, width) in [("", CGFloat(1040)), ("-narrow", 460)] {
            render("comments-editor\(name)-" + mode.rawValue, width, 1700, AnyView(
                TaskDetailEditor(task: task, isNew: false, store: store, theme: mode.theme, onClose: {}, onDelete: {})
                    .environment(\.theme, mode.theme).environment(session).background(mode.theme.raised)))
        }
    }
    comments.opened(task.id)
    comments.type("I can take the second one.", at: .reply(to: question), on: task.id)
    comments.start(.edit(mine), on: task.id, with: "Tested with 40 people.")
    comments.type("Tested with 40 people and two teams.", at: .edit(mine), on: task.id)
    comments.type("Ready to merge?", at: .new(task: task.id), on: task.id)
    api.offline = true
    wait { await comments.post(.new(task: task.id)) }
    for mode in [ThemeMode.dark, .light] { render("comments-writing-" + mode.rawValue, 460, 1060, section(460, mode)) }
    api.offline = false
    for draft in comments.drafts.keys { comments.cancel(draft) }
}
#endif
