import SwiftUI

/// The task editor inside the main window. It grows out of the card or row that
/// opened it, and the page behind stays visible.
struct TaskEditorPanel: View {
    let presentation: TaskPresentation
    @Bindable var state: AppState
    let store: Store
    let onClosed: () -> Void
    private var presented: Bool { state.taskEdit?.id == presentation.id }

    var body: some View {
        MorphPanel(presented: presented, source: state.taskSource, width: 1000, height: 684,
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

extension View {
    /// Remembers where a task is drawn, for the editor to open from.
    func tracksTaskFrame(_ id: UUID, in state: AppState) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { state.taskFrames[id] = $0 }
    }
}
