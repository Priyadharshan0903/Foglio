#if FOGLIO_DEV
import SwiftUI

/// Follows a task or stops following it. It is saved at once and is not part of the task's draft.
struct FollowButton: View {
    let taskID: UUID
    let session: WorkspaceSession
    let comments: TeamComments
    @State private var following: Bool?
    @State private var working = false
    @State private var problem: String?
    @Environment(\.theme) private var theme

    var body: some View {
        Button {
            guard let following, !working else { return }
            working = true
            Task {
                do { self.following = try await session.follow(!following, task: taskID) } catch { problem = WorkspaceSession.explain(error) }
                working = false
            }
        } label: { Label(following == true ? "Unfollow" : "Follow", icon: .bell) }
            .buttonStyle(.flat).font(Theme.font(.label)).foregroundStyle(theme.muted)
            .padding(.horizontal, 8).frame(height: Theme.Size.control).hoverHighlight(theme, cornerRadius: Theme.Radius.small)
            .fixedSize().disabled(following == nil || working)
            .help(following == true ? "You get notifications about this task" : "Get notifications about this task")
            // Commenting makes someone follow the task.
            .task(id: comments.posted) { if let latest = await session.follows(taskID) { following = latest } }
            .alert("Couldn’t save this", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK") { problem = nil }
            } message: { Text(problem ?? "") }
    }
}
#endif
