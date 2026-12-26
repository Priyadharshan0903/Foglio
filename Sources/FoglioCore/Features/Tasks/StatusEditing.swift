import SwiftUI

/// How the columns of a board change: in the library on this Mac, or on a team's server.
/// Each change returns what went wrong, for the view to show.
@MainActor
struct StatusEditing {
    struct Refusal { let message: String; var needsDestination = false }
    let categories: [TaskWorkflow]
    /// Only a server keeps a color. In Personal it follows from the category.
    var hasColors = false
    /// The color is "#rrggbb", or `nil` for that of the category.
    let add: (_ name: String, _ category: TaskWorkflow, _ color: String?) async -> String?
    let edit: (_ status: TaskBoardStatus, _ name: String, _ color: String?) async -> String?
    let move: (_ id: String, _ position: Int) async -> String?
    let delete: (_ status: TaskBoardStatus, _ destinationID: String?) async -> Refusal?

    static func personal(_ store: Store) -> StatusEditing {
        StatusEditing(categories: TaskWorkflow.personal,
                      add: { name, category, _ in store.failure { _ = try store.addStatus(name: name, category: category) } },
                      edit: { status, name, _ in store.failure { try store.updateStatus(id: status.id, name: name) } },
                      move: { id, position in store.failure { try store.updateStatus(id: id, position: position) } },
                      delete: { status, destination in
                          store.failure { try store.deleteStatus(id: status.id, movingTasksTo: destination ?? status.category.builtInID) }.map { Refusal(message: $0) }
                      })
    }
}

/// Finds who may change the columns of the library on screen.
@MainActor
struct StatusEditingAccess: DynamicProperty {
    #if FOGLIO_DEV
    @Environment(WorkspaceSession.self) private var workspaces: WorkspaceSession?
    #endif

    /// `nil` in a team where only owners and admins can change them.
    func editing(_ store: Store) -> StatusEditing? {
        if store.canEditStatuses { return .personal(store) }
        #if FOGLIO_DEV
        return workspaces?.statusEditing
        #else
        return nil
        #endif
    }
}
