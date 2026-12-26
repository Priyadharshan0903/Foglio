#if FOGLIO_DEV
import SwiftUI

/// Notifications from all of a person's teams, newest first.
struct InboxView: View {
    let session: WorkspaceSession
    private var inbox: Inbox { session.inbox }
    @Environment(\.theme) private var theme

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if let text = inbox.notice {
                        NoticeBar(text) { Button("Dismiss") { inbox.notice = nil } }.padding(.bottom, 8)
                    }
                    if let problem = inbox.problem {
                        NoticeBar(problem) { Button("Try again") { Task { await inbox.refresh() } } }.padding(.bottom, 8)
                    }
                    list
                }
                .padding(.horizontal, Theme.Size.gutter - 10).padding(.vertical, 16)
                .frame(width: TodayView.columnWidth(in: geometry.size.width)).frame(maxWidth: .infinity)
            }
        }
        .pageBar(theme) {
            PageHeader("Inbox", subtitle: subtitle) {
                Button("Mark all as read") { Task { await inbox.markAllRead() } }.buttonStyle(.secondaryAction).disabled(inbox.unread == 0)
            }.overlay(alignment: .bottom) { PageLine() }
        }
        .background(theme.page).tint(theme.accentDeep)
        .task { await inbox.refresh() }
    }

    private var subtitle: String? {
        guard inbox.notifications != nil else { return nil }
        return inbox.unread == 0 ? "Nothing new" : "\(inbox.unread) unread"
    }

    @ViewBuilder private var list: some View {
        if let items = inbox.notifications {
            ForEach(items) { InboxRow(item: $0, session: session) }
            if inbox.hasMore {
                Button("Show older") { Task { await inbox.loadMore() } }.buttonStyle(.secondaryAction)
                    .disabled(inbox.loadingMore).frame(maxWidth: .infinity).padding(.top, 12)
            } else if items.isEmpty {
                EmptyMessage("Nothing here yet", "You hear about tasks that you create, are assigned to, comment on or follow.").padding(.top, 60)
            }
        } else if inbox.problem == nil {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.top, 60).accessibilityLabel("Loading your inbox")
        }
    }
}

private struct InboxRow: View {
    let item: TeamNotification
    let session: WorkspaceSession
    private var inbox: Inbox { session.inbox }
    @Environment(\.theme) private var theme

    private var team: String? { session.organizations.lazy.flatMap(\.teams).first { $0.id == item.teamId }?.name }
    private var actor: String { inbox.actor(of: item) }
    private var action: String { inbox.action(of: item) }

    var body: some View {
        HStack(alignment: .top, spacing: 4) {
            Button { Task { await session.open(item) } } label: { content }
                .buttonStyle(.flat).modifier(SettingsFocus()).disabled(inbox.opening != nil || session.busy)
                .accessibilityLabel("\(item.isUnread ? "Unread. " : "")\(actor) \(action). \(item.ticket), \(item.taskTitle)")
                .accessibilityValue([item.commentText, team, TaskHistoryText.time(item.createdAt)].compactMap { $0 }.joined(separator: ". "))
                .accessibilityHint("Opens the task")
            ZStack {
                if inbox.opening == item.id { ProgressView().controlSize(.small).accessibilityLabel("Opening") } else if item.isUnread {
                    Button { mark(read: true) } label: {
                        GlyphIcon(.check).foregroundStyle(theme.muted).iconButtonFrame().hoverHighlight(theme, cornerRadius: Theme.Radius.control)
                    }.buttonStyle(.flat).help("Mark as read").accessibilityLabel("Mark as read")
                }
            }.frame(width: Theme.Size.control, height: Theme.Size.control).padding(.top, 6)
        }
        .contextMenu { Button(item.isUnread ? "Mark as read" : "Mark as unread") { mark(read: item.isUnread) } }
    }

    private func mark(read: Bool) { Task { await inbox.mark(item, read: read) } }

    private var content: some View {
        HStack(alignment: .top, spacing: 10) {
            Circle().fill(item.isUnread ? theme.accentDeep : .clear).frame(width: 7, height: 7).frame(height: Theme.scaled(20))
            VStack(alignment: .leading, spacing: 4) {
                Text("\(Text(actor).fontWeight(.semibold)) \(action)")
                    .font(Theme.font(.body)).foregroundStyle(theme.text).fixedSize(horizontal: false, vertical: true)
                if let text = item.commentText, !text.isEmpty {
                    Text(text).font(Theme.font(.body)).foregroundStyle(theme.muted).lineLimit(2)
                }
                HStack(spacing: 6) {
                    Text(item.ticket).monospacedDigit().fixedSize()
                    Text(item.taskTitle).foregroundStyle(theme.text)
                }.font(Theme.font(.label)).foregroundStyle(theme.muted).lineLimit(1)
                Text([team, TaskHistoryText.time(item.createdAt)].compactMap { $0 }.joined(separator: " · "))
                    .font(Theme.font(.caption)).monospacedDigit().foregroundStyle(theme.muted).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .multilineTextAlignment(.leading)
        .padding(.horizontal, 10).padding(.vertical, Theme.spaced(10))
        .hoverHighlight(theme, cornerRadius: Theme.Radius.control)
    }
}
#endif
