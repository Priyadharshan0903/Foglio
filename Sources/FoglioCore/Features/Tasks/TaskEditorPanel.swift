import SwiftUI

/// The task editor inside the main window: a drawer beside the page for a task,
/// and a dialog for a new one.
struct TaskEditorPanel: View {
    let presentation: TaskPresentation
    @Bindable var state: AppState
    let store: Store
    let onClosed: () -> Void
    private var presented: Bool { state.taskEdit?.id == presentation.id }

    var body: some View {
        OverlayPanel(placement: presentation.isNew ? .center(CGSize(width: Theme.scaled(640), height: Theme.scaled(700)))
                                                   : .trailing(width: Theme.scaled(700)), presented: presented,
                     onBackdrop: { if state.closeTaskOnOutsideClick { state.requestTaskClose() } }, onClosed: onClosed) {
            TaskDetailEditor(task: presentation.task, isNew: presentation.isNew, store: store, theme: state.theme,
                             closeOnOutsideClick: $state.closeTaskOnOutsideClick, closeRequests: state.taskCloseRequests,
                             onDraftChange: { if presented { state.taskDraftChanged = $0 } },
                             onClose: state.closeTask, onOpen: state.showRelatedTask,
                             onDelete: { state.deleteTask(presentation.task, in: store); state.closeTask() })
                .id(presentation.id)
                .accessibilityElement(children: .contain).accessibilityLabel(presentation.isNew ? "New task" : "Task \(presentation.task.ticketID)")
                .accessibilityAddTraits(.isModal)
        }
    }
}
