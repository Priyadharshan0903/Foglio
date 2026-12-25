import SwiftUI

/// Where tasks open: a panel at the right edge of the window, or a dialog.
/// The raw values are the stored preference.
enum TaskPlacement: String, CaseIterable, Identifiable {
    case drawer, dialog
    var id: String { rawValue }
    var label: String { switch self { case .drawer: "Side panel"; case .dialog: "Dialog" } }
}

/// The task editor inside the main window.
struct TaskEditorPanel: View {
    let presentation: TaskPresentation
    @Bindable var state: AppState
    let store: Store
    /// The side panel has the page beside it instead of over it.
    let besidePage: Bool
    let onClosed: () -> Void
    private var presented: Bool { state.taskEdit?.id == presentation.id }

    private var placement: PanelPlacement {
        state.taskPlacement == .dialog ? .center(CGSize(width: Theme.scaled(1040), height: Theme.scaled(780))) : .trailing(width: state.sidePanelWidth)
    }

    var body: some View {
        OverlayPanel(placement: placement, presented: presented, besidePage: besidePage,
                     onBackdrop: { if state.closeTaskOnOutsideClick { state.requestTaskClose() } }, onClosed: onClosed) {
            TaskDetailEditor(task: presentation.task, isNew: presentation.isNew, store: store, theme: state.theme,
                             placement: $state.taskPlacement, closeOnOutsideClick: $state.closeTaskOnOutsideClick, closeRequests: state.taskCloseRequests,
                             switchRequests: state.taskSwitchRequests, switchTo: state.taskSwitch,
                             onDraftChange: { if presented { state.taskDraftChanged = $0 } },
                             onClose: state.closeTask, onOpen: state.showRelatedTask,
                             onDelete: { state.deleteTask(presentation.task, in: store); state.closeTask() })
                .id(presentation.id)
                .accessibilityElement(children: .contain).accessibilityLabel(presentation.isNew ? "New task" : "Task \(presentation.task.ticketID)")
                .accessibilityAddTraits(besidePage ? [] : .isModal)
                .overlay(alignment: .leading) {
                    if state.taskPlacement == .drawer { SidePanelResizer(width: $state.sidePanelWidth) }
                }
        }
    }
}
