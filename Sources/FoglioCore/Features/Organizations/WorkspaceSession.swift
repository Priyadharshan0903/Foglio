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
        if let team {
            let directory = personal.root.appendingPathComponent("teams", isDirectory: true)
                .appendingPathComponent(team.id.uuidString, isDirectory: true)
            let next = Store(root: directory, teamKey: team.ticketKey)
            next.load()
            if let error = next.persistenceError {
                message = "Couldn’t open this workspace. \(error)"
                return
            }
            store = next
        } else {
            store = personal
        }
        state.forgetDeletedTask(in: outgoing)
        state.resetForWorkspace(teamID: team?.id)
        activeTeam = team
        defaults.set(team?.id.uuidString, forKey: "activeTeam")
        defaults.set(true, forKey: "workspaceChosen")
        onboarding = false
    }
}
#endif
