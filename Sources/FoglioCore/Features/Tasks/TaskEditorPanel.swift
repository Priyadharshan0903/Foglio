import SwiftUI

/// Where an existing task opens. A new one always opens as a dialog.
enum TaskPlacement: String, CaseIterable, Identifiable {
    case dialog, drawer
    var id: String { rawValue }
    var label: String { switch self { case .dialog: "Centered dialog"; case .drawer: "Side drawer" } }
}

/// The task editor inside the main window.
struct TaskEditorPanel: View {
    let presentation: TaskPresentation
    @Bindable var state: AppState
    let store: Store
    let onClosed: () -> Void
    private var presented: Bool { state.taskEdit?.id == presentation.id }

    private var placement: PanelPlacement {
        if presentation.isNew || state.taskPlacement == .dialog { return .center(CGSize(width: Theme.scaled(1040), height: Theme.scaled(780))) }
        return .trailing(width: Theme.scaled(860))
    }

    var body: some View {
        OverlayPanel(placement: placement, presented: presented,
                     onBackdrop: { if state.closeTaskOnOutsideClick { state.requestTaskClose() } }, onClosed: onClosed) {
            TaskDetailEditor(task: presentation.task, isNew: presentation.isNew, store: store, theme: state.theme,
                             placement: $state.taskPlacement, closeOnOutsideClick: $state.closeTaskOnOutsideClick, closeRequests: state.taskCloseRequests,
                             onDraftChange: { if presented { state.taskDraftChanged = $0 } },
                             onClose: state.closeTask, onOpen: state.showRelatedTask,
                             onDelete: { state.deleteTask(presentation.task, in: store); state.closeTask() })
                .id(presentation.id)
                .accessibilityElement(children: .contain).accessibilityLabel(presentation.isNew ? "New task" : "Task \(presentation.task.ticketID)")
                .accessibilityAddTraits(.isModal)
        }
    }
}
