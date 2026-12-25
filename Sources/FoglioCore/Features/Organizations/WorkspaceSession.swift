#if FOGLIO_DEV
import Foundation
import Observation

/// One active local library. The personal store remains attached to the
/// connector throughout the session, even when the UI changes teams.
@Observable @MainActor
final class WorkspaceSession {
    enum Connection: String {
        case unknown = "Not checked"
        case connected = "Connected"
        case offline = "Offline"
    }

    private let api: WorkspaceAPI
    private let defaults: UserDefaults
    private let personal: Store
    let state: AppState
    private(set) var store: Store
    private(set) var organizations: [Organization] = []
    private(set) var activeTeam: WorkspaceTeam?
    private(set) var connection = Connection.unknown
    private(set) var onboarding: Bool
    private(set) var restoring: Bool
    private(set) var busy = false
    private(set) var refreshing = false
    var message: String?
    var settingsRequest = 0
    private var generation = 0
    /// Why team tasks are not in step with the server, or `nil` when they are.
    private(set) var syncProblem: String?
    private(set) var syncConflict: TeamTaskSync.Conflict?
    /// The active team's GitHub repositories, or `nil` until the server has answered.
    private(set) var repositories: [TeamRepository]?
    @ObservationIgnored private var sync: TeamTaskSync?
    @ObservationIgnored private var scheduledSync: Task<Void, Never>?

    var activeOrganization: Organization? {
        guard let activeTeam else { return nil }
        return organizations.first { $0.teams.contains(activeTeam) }
    }
    private var savedTeam: UUID? {
        defaults.string(forKey: "activeTeam").flatMap(UUID.init(uuidString:))
    }
    var needsRefresh: Bool {
        !onboarding && !restoring && (activeTeam != nil || !organizations.isEmpty || defaults.bool(forKey: "hasMemberships"))
    }
    var canCapture: Bool { !onboarding && !restoring && !busy }

    init(state: AppState, personal: Store, defaults: UserDefaults, api: WorkspaceAPI) {
        self.state = state
        self.personal = personal
        self.defaults = defaults
        self.api = api
        store = personal
        let hasChosen = defaults.bool(forKey: "workspaceChosen")
        onboarding = !hasChosen
        restoring = hasChosen && defaults.string(forKey: "activeTeam") != nil
    }

    func start() async {
        if let savedTeam, activeTeam == nil {
            restoring = true
            await perform(.list, selecting: savedTeam)
            restoring = false
            if activeTeam == nil { onboarding = true }
        } else if needsRefresh {
            await refresh()
        }
    }

    func manageOrganizations() {
        state.search = ""
        state.endNoteSelection()
        state.section = .settings
        settingsRequest += 1
    }

    func usePersonal() {
        guard !busy else { return }
        message = nil
        activate(nil)
    }

    /// A foreground action supersedes any refresh still in flight.
    func perform(_ action: WorkspaceAction, selecting teamID: UUID? = nil) async {
        guard !busy else { return }
        busy = true
        generation += 1
        message = nil
        defer { busy = false }
        do {
            let result = try await api.memberships(action)
            apply(result)
            if let id = teamID ?? result.selectedTeamId {
                guard let team = team(with: id) else {
                    message = "You no longer have access to this team. Choose another workspace."
                    return
                }
                activate(team)
            }
        } catch { failed(error) }
    }

    func invite(team: UUID) async -> String? {
        guard !busy else { return nil }
        busy = true
        generation += 1
        message = nil
        defer { busy = false }
        do {
            let code = try await api.invite(team: team)
            connection = .connected
            return code
        } catch { failed(error); return nil }
    }

    func syncTasks() async {
        guard let sync else { return }
        do {
            let outcome = try await sync.run()
            guard sync === self.sync else { return }
            connection = .connected
            syncProblem = outcome.problem
            if let conflict = outcome.conflict { syncConflict = conflict }
        } catch {
            guard sync === self.sync, !Task.isCancelled else { return }
            if let error = error as? WorkspaceError {
                syncProblem = error.message
                // Access may have been removed. Refreshing returns to Personal if so.
                if error.status == 403 { await refresh() }
            } else {
                connection = .offline
                syncProblem = "Can’t reach the server. Changes are saved here and will be sent later."
            }
        }
    }

    func loadRepositories() async {
        guard let team = activeTeam?.id, let list = try? await api.repositories(team: team), team == activeTeam?.id else { return }
        repositories = list
    }

    /// These return what went wrong, for the view to show.
    func connect(_ repository: String) async -> String? {
        await changePullRequests { team, _ in
            let list = try await api.connect(team: team, repository: repository)
            if team == activeTeam?.id { repositories = list }
        }
    }

    func disconnect(_ repository: TeamRepository) async -> String? {
        await changePullRequests { team, _ in
            try await api.disconnect(team: team, repository: repository.id)
            if team == activeTeam?.id { repositories?.removeAll { $0 == repository } }
        }
    }

    func linkPullRequest(_ url: String, to task: UUID) async -> String? {
        await changePullRequests { _, sync in try await sync.link(url, to: task) }
    }

    func unlink(_ pullRequest: TaskPullRequest, from task: UUID) async -> String? {
        await changePullRequests { _, sync in try await sync.unlink(pullRequest, from: task) }
    }

    private func changePullRequests(_ change: (UUID, TeamTaskSync) async throws -> Void) async -> String? {
        guard let team = activeTeam?.id, let sync else { return nil }
        do { try await change(team, sync) } catch {
            return (error as? WorkspaceError)?.message ?? "Can’t reach the server. Try again when you’re online."
        }
        await syncTasks()
        return nil
    }

    /// The other version is in a note, because the task now has the teammate's text.
    func openConflict() {
        guard let conflict = syncConflict else { return }
        syncConflict = nil
        state.search = ""
        state.folderFilter = nil
        state.section = .notes
        state.activeNoteId = conflict.noteID
    }

    /// Waits a moment, so several quick edits are sent together.
    private func scheduleSync() {
        scheduledSync?.cancel()
        scheduledSync = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            await self?.syncTasks()
        }
    }

    func refresh() async {
        guard !busy, !refreshing, !onboarding else { return }
        refreshing = true
        let current = generation
        defer { refreshing = false }
        do {
            let result = try await api.memberships(.list)
            guard generation == current, !Task.isCancelled, store.editingTaskIds.isEmpty else { return }
            if connection == .offline { message = nil }
            apply(result)
        } catch {
            guard generation == current, !Task.isCancelled else { return }
            failed(error)
        }
    }

    private func failed(_ error: Error) {
        if let error = error as? WorkspaceError {
            message = error.message
            if !error.inputRejected { connection = .unknown }
        } else {
            if busy || state.section == .settings || (activeTeam != nil && connection != .offline) {
                message = "Can’t reach the local team API. Run make dev-backend and try again."
            }
            connection = .offline
        }
    }

    private func team(with id: UUID) -> WorkspaceTeam? {
        organizations.lazy.compactMap { $0.teams.first { $0.id == id } }.first
    }

    private func apply(_ result: Memberships) {
        organizations = result.organizations
        defaults.set(!organizations.isEmpty, forKey: "hasMemberships")
        connection = .connected
        if let id = activeTeam?.id {
            if let current = team(with: id) {
                activeTeam = current
            } else {
                activate(nil)
                message = "Team access changed. You’re back in Personal."
            }
        }
    }

    private func activate(_ team: WorkspaceTeam?) {
        store.flushPendingSaves()
        if let error = store.persistenceError {
            message = "Couldn’t save this workspace. \(error)"
            return
        }
        let outgoing = store
        let next: Store
        if let team {
            let directory = personal.root.appendingPathComponent("teams", isDirectory: true)
                .appendingPathComponent(team.id.uuidString, isDirectory: true)
            next = Store(root: directory, teamKey: team.ticketKey)
            next.load()
            if let error = next.persistenceError {
                message = "Couldn’t open this workspace. \(error)"
                return
            }
        } else {
            next = personal
        }
        scheduledSync?.cancel()
        sync?.stop()
        store.onTaskChange = nil
        store = next
        sync = team.map { TeamTaskSync(store: next, team: $0, api: api) }
        if team != nil { next.onTaskChange = { [weak self] in self?.scheduleSync() } }
        (syncProblem, syncConflict, repositories) = (nil, nil, nil)
        state.forgetDeletedTask(in: outgoing)
        state.resetForWorkspace(teamID: team?.id)
        activeTeam = team
        defaults.set(team?.id.uuidString, forKey: "activeTeam")
        defaults.set(true, forKey: "workspaceChosen")
        onboarding = false
    }
}
#endif
