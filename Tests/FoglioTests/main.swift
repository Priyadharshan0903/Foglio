@testable import FoglioCore
import Foundation

// Renders the requested images and leaves the checks out.
if ProcessInfo.processInfo.environment["FOGLIO_PREVIEWS_ONLY"] != nil {
    MainActor.assumeIsolated {
        renderPreviewsIfRequested(); renderTaskPreviewsIfRequested(); renderPagePreviewsIfRequested()
        renderSettingsPreviewsIfRequested(); renderLandingAssetsIfRequested()
    }
    exit(0)
}

designTokenTests()
MainActor.assumeIsolated { themeTests() }
MainActor.assumeIsolated { themeSurfaceTests() }
MainActor.assumeIsolated { shortcutTests() }
markdownTests()
notesTests()
MainActor.assumeIsolated { noteCursorTests() }
MainActor.assumeIsolated { continuousEditorTests() }
MainActor.assumeIsolated { richEditorTests() }
MainActor.assumeIsolated { editorUndoTests() }
MainActor.assumeIsolated { taskWorkflowTests() }
MainActor.assumeIsolated { taskWorkspaceTests() }
MainActor.assumeIsolated { canceledStatusTests(); waitingStatusTests() }
MainActor.assumeIsolated { taskOrderingTests() }
taskDragFeedbackTests()
MainActor.assumeIsolated { taskDragScrollTests() }
MainActor.assumeIsolated { taskEditorTests(); personFieldTests() }
MainActor.assumeIsolated { taskCompletionTests() }
MainActor.assumeIsolated { attachmentTests() }
sourceModeTests()
calendarLabelTests()
calendarPeriodTests()
datePickerTests()
icsTests()
importerTests()
MainActor.assumeIsolated { snapshotAgeTests() }
MainActor.assumeIsolated { calendarURLTests() }
MainActor.assumeIsolated { weekRangeTests() }
MainActor.assumeIsolated { storeTests() }
MainActor.assumeIsolated { renameTests() }
MainActor.assumeIsolated { folderTests() }
MainActor.assumeIsolated { selectionTests() }
MainActor.assumeIsolated { folderExportTests() }
taskListQueryTests()
MainActor.assumeIsolated { taskGroupingTests() }
boardLayoutTests()
MainActor.assumeIsolated { noteTypingSaveTests() }
MainActor.assumeIsolated { tasksTests() }
MainActor.assumeIsolated { laneTests() }
MainActor.assumeIsolated { trashTests() }
MainActor.assumeIsolated { todayTests() }
MainActor.assumeIsolated { searchTests(); runSearchKeyboardTests() }
MainActor.assumeIsolated { exportTests() }

MainActor.assumeIsolated { renderPreviewsIfRequested() }
MainActor.assumeIsolated { renderTaskPreviewsIfRequested() }
MainActor.assumeIsolated { renderPagePreviewsIfRequested() }
MainActor.assumeIsolated { renderSettingsPreviewsIfRequested() }
MainActor.assumeIsolated { renderLandingAssetsIfRequested() }
connectorProtocolTests()
Task { @MainActor in
    #if FOGLIO_DEV
    await webSignInTests()
    await teamTaskSyncTests()
    await teamStatusTests()
    await teamStatusEditingTests()
    await teamPlanTests()
    await teamCycleTests()
    await teamDueDayTests()
    await teamTaskDetailsTests()
    await teamTrashTests()
    await teamAssigneeTests()
    await teamNoteSyncTests()
    await teamCommentTests()
    await inboxTests()
    await workspaceTests()
    await signInTests()
    await memberTests()
    await taskHistoryTests()
    #endif
    await calendarReloadTests()
    await connectorIntegrationTests()
    Check.finish()
}
dispatchMain()
