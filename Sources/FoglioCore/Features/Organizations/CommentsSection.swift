#if FOGLIO_DEV
import SwiftUI

/// What teammates say about a task. Comments are posted at once and are not part of the
/// task's draft.
struct CommentsSection: View {
    let taskID: UUID
    let store: Store
    let session: WorkspaceSession
    let comments: TeamComments
    /// Resolved threads that were opened to read.
    @State private var shown: Set<UUID> = []
    @State private var deleting: TaskComment?
    @Environment(\.theme) private var theme

    private var strangers: Set<UUID> { comments.authors(on: taskID).subtracting(store.people.map(\.id)) }
    private var me: UUID? { store.people.first(where: \.isCurrentUser)?.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 7) {
                Text("Comments").font(Theme.font(.heading, .medium)).foregroundStyle(theme.text).accessibilityAddTraits(.isHeader)
                let count = comments.count(on: taskID)
                if count > 0 {
                    Text("\(count)").font(Theme.font(.label)).monospacedDigit().foregroundStyle(theme.muted)
                        .accessibilityLabel(count == 1 ? "1 comment" : "\(count) comments")
                }
                Spacer(minLength: 0)
                FollowButton(taskID: taskID, session: session, comments: comments)
            }.frame(minHeight: Theme.Size.control)
            if let problem = comments.problem(on: taskID) {
                NoticeBar(problem) { Button("Try again") { Task { await comments.load(taskID) } } }
            }
            if let threads = comments.threads(on: taskID) {
                ForEach(threads) { thread($0) }
            } else if comments.problem(on: taskID) == nil {
                ProgressView().controlSize(.small).accessibilityLabel("Loading comments")
            }
            CommentComposer(comments: comments, place: .new(task: taskID), task: taskID, prompt: "Add a comment…", action: "Comment")
        }
        .onAppear {
            comments.opened(taskID)
            Task { await comments.load(taskID) }
        }
        .onDisappear { comments.closed(taskID) }
        // Someone who joined the team since the last sync has no name here yet.
        .task(id: strangers) { if !strangers.isEmpty { await session.loadPeople() } }
        .alert("Delete this comment?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { comment in
            Button("Delete", role: .destructive) { Task { await comments.delete(comment) } }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("It is deleted for everyone in the team. Replies to it stay. This can’t be undone.") }
    }

    @ViewBuilder private func thread(_ thread: TeamComments.Thread) -> some View {
        let first = thread.first, resolved = first.resolvedAt != nil
        VStack(alignment: .leading, spacing: 14) {
            if resolved { resolvedBar(thread) }
            if !resolved || shown.contains(first.id) {
                row(first, in: thread)
                if !thread.replies.isEmpty || comments.drafts[.reply(to: first.id)] != nil {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(thread.replies) { row($0, in: thread) }
                        if comments.drafts[.reply(to: first.id)] != nil {
                            CommentComposer(comments: comments, place: .reply(to: first.id), task: taskID, prompt: "Reply…", action: "Reply")
                        }
                    }.padding(.leading, Theme.scaled(24) + 10)
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func resolvedBar(_ thread: TeamComments.Thread) -> some View {
        let open = shown.contains(thread.id), replies = thread.replies.count
        let about = [name(of: thread.first), replies == 0 ? nil : replies == 1 ? "1 reply" : "\(replies) replies"].compactMap { $0 }.joined(separator: " · ")
        return HStack(spacing: 8) {
            Button { Motion.perform { if open { shown.remove(thread.id) } else { shown.insert(thread.id) } } } label: {
                HStack(spacing: 8) {
                    GlyphIcon(.circleCheck).foregroundStyle(theme.done)
                    Text("Resolved").font(Theme.font(.label, .medium)).foregroundStyle(theme.text).fixedSize()
                    Text(about).font(Theme.font(.label)).foregroundStyle(theme.muted).lineLimit(1)
                    GlyphIcon(open ? .chevronUp : .chevronDown, .small).foregroundStyle(theme.muted)
                }.padding(.horizontal, 8).frame(height: Theme.Size.control).hoverHighlight(theme, cornerRadius: Theme.Radius.small)
            }
            .buttonStyle(.flat).padding(.leading, -8)
            .accessibilityLabel("Resolved thread, \(about)").accessibilityHint(open ? "Hides the comments" : "Shows the comments")
            Spacer(minLength: 0)
            small("Reopen", of: thread.first) { Task { await comments.resolve(thread.first, false) } }
        }
    }

    private func name(of comment: TaskComment) -> String {
        comment.authorId.map { store.name(of: .person($0)) } ?? "Deleted account"
    }

    private func row(_ comment: TaskComment, in thread: TeamComments.Thread) -> some View {
        let name = name(of: comment), editing = comments.drafts[.edit(comment.id)] != nil, isFirst = comment.id == thread.id
        return HStack(alignment: .top, spacing: 10) {
            Text(name.prefix(1).uppercased()).font(Theme.font(.label, .semibold)).foregroundStyle(theme.text)
                .frame(width: Theme.scaled(24), height: Theme.scaled(24)).background(theme.track, in: Circle()).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(name).font(Theme.font(.body, .medium)).foregroundStyle(theme.text).lineLimit(1)
                        .help(comment.authorId.map { store.label(of: .person($0)) } ?? name)
                    Text(TaskHistoryText.time(comment.createdAt) + (comment.editedAt == nil ? "" : " · Edited"))
                        .font(Theme.font(.label)).monospacedDigit().foregroundStyle(theme.muted).lineLimit(1).layoutPriority(1)
                    Spacer(minLength: 4)
                    if comment.deletedAt == nil, !editing { options(comment, name) }
                }.frame(height: Theme.scaled(24))
                if comment.deletedAt != nil {
                    Text("This comment was deleted.").font(Theme.font(.body)).italic().foregroundStyle(theme.muted)
                } else if editing {
                    CommentComposer(comments: comments, place: .edit(comment.id), task: taskID, prompt: "Comment", action: "Save")
                } else {
                    CommentText(markdown: comment.body)
                }
                if isFirst, thread.first.resolvedAt == nil, !editing {
                    HStack(spacing: 4) {
                        small("Reply", of: comment) { comments.start(.reply(to: comment.id), on: taskID) }
                        small("Resolve", of: comment) { Task { await comments.resolve(comment, true) } }
                    }.padding(.leading, -8)
                }
            }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Comment by \(name), \(TaskHistoryText.time(comment.createdAt))")
    }

    @ViewBuilder private func options(_ comment: TaskComment, _ name: String) -> some View {
        let mine = comment.authorId != nil && comment.authorId == me
        if mine || session.activeOrganization?.canManage == true {
            ThemedDropdown(title: "Options for the comment by \(name)", theme: theme, symbol: .ellipsis, options:
                (mine ? [DropdownOption("Edit", .pencil) { comments.start(.edit(comment.id), on: taskID, with: comment.body) }] : [])
                    + [DropdownOption("Delete…", .trash) { deleting = comment }])
                .disabled(comments.changing.contains(comment.id))
        }
    }

    private func small(_ title: String, of comment: TaskComment, perform: @escaping () -> Void) -> some View {
        Button(title, action: perform).buttonStyle(.flat).font(Theme.font(.label, .medium)).foregroundStyle(theme.muted)
            .padding(.horizontal, 8).frame(height: Theme.scaled(24)).hoverHighlight(theme, cornerRadius: Theme.Radius.small)
            .disabled(comments.changing.contains(comment.id)).accessibilityLabel("\(title), comment by \(name(of: comment))")
    }
}

/// Where a comment, a reply or an edit is typed. The text is kept until it is posted or canceled.
private struct CommentComposer: View {
    let comments: TeamComments
    let place: TeamComments.Place
    let task: UUID
    let prompt: String
    let action: String
    @State private var controller = NoteEditorController()
    @State private var id = UUID()
    @State private var height: CGFloat = 0
    @State private var focused = false
    @Environment(\.theme) private var theme

    private var text: String { comments.text(at: place) }
    private var blank: Bool { comments.drafts[place]?.isBlank ?? true }
    private var posting: Bool { comments.posting.contains(place) }
    private var isNew: Bool { place == .new(task: task) }
    private static let inset: CGFloat = 10

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
        VStack(alignment: .leading, spacing: 8) {
            ContinuousNoteEditor(noteID: id, markdown: text, color: NSColor(theme.text), checklistAccent: NSColor(theme.accent),
                                 checklistInk: NSColor(theme.onAccent), checklistOutline: NSColor(theme.muted), controller: controller,
                                 requestFocus: !isNew && comments.drafts[place]?.isUntouched == true,
                                 onChange: { comments.type($0, at: place, on: task) }, onBlur: {}, onFocus: { focused = $0 },
                                 accessibilityName: isNew ? "New comment" : action == "Reply" ? "Reply" : "Edit comment",
                                 linkColor: NSColor(theme.accentDeep), codeBackground: NSColor(theme.codeBg), inset: Self.inset, scrolls: false,
                                 onHeight: { height = $0 })
                .frame(height: max(height, Theme.scaled(isNew && blank && !focused ? 38 : 62)))
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text(prompt).font(Theme.font(.document)).foregroundStyle(theme.muted).padding(Self.inset).allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .background(theme.field, in: shape)
                .overlay { shape.strokeBorder(focused ? theme.accentDeep : theme.line).allowsHitTesting(false) }
                .disabled(posting).opacity(posting ? 0.6 : 1)
            if let problem = comments.draftProblems[place] {
                Text(problem).font(Theme.font(.label)).foregroundStyle(theme.clay).fixedSize(horizontal: false, vertical: true)
            }
            if !isNew || !blank {
                HStack(spacing: 8) {
                    Button(action) { Task { await comments.post(place) } }.buttonStyle(.primaryAction).disabled(blank || posting)
                        .keyboardShortcut(focused ? KeyboardShortcut(.return, modifiers: .command) : nil).help("\(action) (⌘Return)")
                    if !isNew { Button("Cancel") { comments.cancel(place) }.buttonStyle(.secondaryAction).disabled(posting) }
                    if posting { ProgressView().controlSize(.small).accessibilityLabel("Sending") }
                }
            }
        }
        .motion(value: blank)
        .alert("Files can’t be added to comments", isPresented: Binding(get: { controller.errorMessage != nil }, set: { if !$0 { controller.errorMessage = nil } })) {
            Button("OK") { controller.errorMessage = nil }
        } message: { Text("Attach the file to the task instead.") }
    }
}
#endif
