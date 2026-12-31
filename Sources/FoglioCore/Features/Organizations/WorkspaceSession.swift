#if FOGLIO_DEV
import AppKit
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

    let api: WorkspaceAPI
    private let defaults: UserDefaults
    private let personal: Store
    let state: AppState
    /// `nil` when this Mac is identified by its device key instead of an account.
    let signIn: SignIn?
    private(set) var store: Store
    private(set) var organizations: [Organization] = []
    private(set) var activeTeam: WorkspaceTeam?
    private(set) var connection = Connection.unknown
    private(set) var onboarding: Bool
    private(set) var restoring: Bool
    private(set) var busy = false
    private(set) var refreshing = false
    /// After signing in, until the server has said which teams the person has.
    private(set) var findingTeams = false
    var message: String?
    var settingsRequest = 0
    private var generation = 0
    /// Why team tasks or notes are not in step with the server, or `nil` when they are.
    private(set) var syncProblem: String?
    private(set) var syncConflict: TeamTaskSync.Conflict?
    /// Stays until the person has seen it, because the next sync has nothing to say about it.
    private(set) var undoneEdit: String?
    /// The active team's GitHub repositories, or `nil` until the server has answered.
    private(set) var repositories: [TeamRepository]?
    /// The active organization's GitHub accounts, or `nil` until the server has answered.
    private(set) var github: GitHubConnection?
    /// The people in the organization that was opened last.
    private var directory: (organization: UUID, members: [OrganizationMember]?)?
    /// The person is choosing repositories in the browser.
    var waitingForGitHub = false
    private(set) var changingRepository: Int?
    @ObservationIgnored private let openPage: (URL) -> Void
    /// Comments on the active team's tasks.
    private(set) var comments: TeamComments?
    @ObservationIgnored private(set) lazy var inbox = Inbox(api: api) { [weak self] in self?.sessionEnded($0) ?? false }
    /// A note whose other version the person should look at.
    private(set) var noteConflict: TeamNoteSync.Conflict?
    @ObservationIgnored private var sync: TeamTaskSync?
    @ObservationIgnored private var noteSync: TeamNoteSync?
    @ObservationIgnored private var scheduledSync: Task<Void, Never>?

    var activeOrganization: Organization? {
        guard let activeTeam else { return nil }
        return organizations.first { $0.teams.contains(activeTeam) }
    }
    private var savedTeam: UUID? {
        defaults.string(forKey: "activeTeam").flatMap(UUID.init(uuidString:))
    }
    var needsSignIn: Bool { signIn != nil && signIn?.account == nil }
    /// This Mac has teams made with its device key. They belong to the key, so they are not
    /// in the person's account. Before this was recorded, any team file on this Mac counts.
    var leavesTeamsBehind: Bool {
        guard needsSignIn else { return false }
        if let known = defaults.object(forKey: "teamsWithoutAccount") as? Bool { return known }
        let folder = personal.root.appendingPathComponent("teams", isDirectory: true)
        return (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles))?.isEmpty == false
    }
    var needsRefresh: Bool {
        !needsSignIn && !onboarding && !restoring && (activeTeam != nil || !organizations.isEmpty || defaults.bool(forKey: "hasMemberships"))
    }
    /// Someone without a team has nothing to hear about. The inbox is there in Personal too.
    var hasInbox: Bool { !needsSignIn && (activeTeam != nil || organizations.contains { !$0.teams.isEmpty }) }
    var canCapture: Bool { !onboarding && !restoring && !busy }

    init(state: AppState, personal: Store, defaults: UserDefaults, api: WorkspaceAPI, signIn: SignIn? = nil,
         openPage: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) }) {
        self.state = state
        self.personal = personal
        self.defaults = defaults
        self.api = api
        self.signIn = signIn
        self.openPage = openPage
        store = personal
        let hasChosen = defaults.bool(forKey: "workspaceChosen")
        onboarding = !hasChosen
        restoring = hasChosen && defaults.string(forKey: "activeTeam") != nil
        if signIn?.account != nil { defaults.set(false, forKey: "teamsWithoutAccount") }
    }

    func start() async {
        if let savedTeam, activeTeam == nil {
            restoring = true
            await perform(.list, selecting: savedTeam)
            restoring = false
            if activeTeam == nil { onboarding = true }
        } else if onboarding, signIn?.account != nil {
            await findTeams()
        } else if needsRefresh {
            await refresh()
        }
    }

    func startSignIn() async {
        guard await signIn?.start() == true else { return }
        defaults.set(false, forKey: "teamsWithoutAccount")
        await findTeams()
    }

    /// Opens the team the person used last, or their first one. Without a team, Welcome
    /// stays open so they can create or join an organization.
    func findTeams() async {
        guard !busy else { return }
        let wanted = activeTeam?.id ?? savedTeam
        (busy, findingTeams, message) = (true, true, nil)
        generation += 1
        defer { (busy, findingTeams) = (false, false) }
        do {
            apply(try await api.memberships(.list))
            guard let team = wanted.flatMap(team(with:)) ?? organizations.lazy.compactMap(\.teams.first).first else {
                if activeTeam == nil { (message, onboarding) = (nil, true) }
                return
            }
            if team.id == activeTeam?.id { onboarding = false } else { activate(team) }
        } catch { failed(error) }
    }

    func showSignIn() {
        message = nil
        onboarding = true
    }

    /// Back to the team that was open, which still works without the server.
    func closeSignIn() {
        guard activeTeam != nil else { return }
        signIn?.cancel()
        onboarding = false
    }

    func showAccount() {
        state.search = ""
        state.endNoteSelection()
        state.requestedSettingsPane = .account
        state.section = .settings
    }

    /// Sends the waiting edits first. Team files stay on this Mac, because the server
    /// may not have answered.
    func signOut() async {
        guard !busy else { return }
        message = nil
        busy = true
        await syncTasks()
        busy = false
        if activeTeam != nil {
            activate(nil)
            guard activeTeam == nil else { return }
        }
        signIn?.signOut()
        organizations = []
        directory = nil
        inbox.reset()
        if state.section == .inbox { state.section = .today }
        connection = .unknown
        defaults.removeObject(forKey: "activeTeam")
        defaults.set(false, forKey: "hasMemberships")
        onboarding = true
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
        guard !needsSignIn else { return showSignIn() }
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

    /// Leaves a team or an organization. The waiting edits go first, because the server
    /// refuses them from someone who has left. The person chose this, so going back to
    /// Personal needs no explanation.
    func leave(_ action: WorkspaceAction) async {
        guard !busy else { return }
        busy = true
        await syncTasks()
        busy = false
        let wasOpen = activeTeam != nil
        await perform(action)
        if wasOpen, activeTeam == nil { message = nil }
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

    /// `nil` until the server has answered for this organization.
    func members(of organization: UUID) -> [OrganizationMember]? {
        directory?.organization == organization ? directory?.members : nil
    }

    /// These return what went wrong, for the view to show. The last known list stays.
    func loadMembers(of organization: UUID) async -> String? {
        if directory?.organization != organization { directory = (organization, nil) }
        do {
            let members = try await api.members(organization: organization)
            guard directory?.organization == organization else { return nil }
            directory = (organization, members)
            return nil
        } catch {
            guard directory?.organization == organization else { return nil }
            return await explainAccess(error)
        }
    }

    /// Without a role, the person is removed. The list is loaded again even after a
    /// failure, because someone else may have made the change first. Making someone the
    /// owner makes the reader an admin, so their own role is read again too.
    func change(_ member: OrganizationMember, in organization: UUID, to role: String?) async -> String? {
        var problem: String?
        do {
            if let role {
                try await api.changeRole(organization: organization, member: member.id, to: role)
            } else {
                try await api.removeMember(organization: organization, member: member.id)
            }
        } catch { problem = await explainAccess(error) }
        let reload = await loadMembers(of: organization)
        if role == "owner", problem == nil { await refresh() }
        return problem ?? reload
    }

    /// Who is on a team, for someone who is on it too.
    func members(on team: UUID) async -> Result<[OrganizationMember], WorkspaceError> {
        do {
            let members = try await api.members(team: team)
            return .success(members)
        } catch { return .failure(WorkspaceError(message: await explainAccess(error))) }
    }

    /// Puts someone from the organization on a team, or takes them off it. Returns what
    /// went wrong, for the view to show.
    func put(_ member: OrganizationMember, on team: UUID, _ on: Bool) async -> String? {
        do {
            if on {
                try await api.addMember(team: team, member: member.id)
            } else {
                try await api.removeMember(team: team, member: member.id)
            }
        } catch { return await explainAccess(error) }
        return nil
    }

    func explainAccess(_ error: Error) async -> String {
        if sessionEnded(error) { return SignIn.Problem.ended.message }
        // The reader's own role may have changed, or they may have been removed.
        if (error as? WorkspaceError)?.status == 403 { await refresh() }
        return Self.explain(error)
    }

    func syncTasks() async {
        guard let sync, !needsSignIn else { return }
        do {
            let outcome = try await sync.run()
            guard sync === self.sync else { return }
            connection = .connected
            if let conflict = outcome.conflict { syncConflict = conflict }
            if let undone = outcome.undone { undoneEdit = undone }
            let noteProblem = try await syncNotes()
            guard sync === self.sync else { return }
            syncProblem = outcome.problem ?? noteProblem
            await comments?.refresh()
        } catch {
            guard sync === self.sync, !Task.isCancelled else { return }
            if sessionEnded(error) { return }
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

    private func syncNotes() async throws -> String? {
        guard let noteSync else { return nil }
        let outcome = try await noteSync.run()
        guard noteSync === self.noteSync else { return nil }
        if let conflict = outcome.conflict { noteConflict = conflict }
        return outcome.problem
    }

    /// `nil` when another team was opened before the server answered. Members load as well,
    /// because the history has only their IDs.
    func history(of task: UUID, before: Int? = nil) async -> Result<TaskHistory, WorkspaceError>? {
        guard let team = activeTeam?.id, let organization = activeOrganization?.id else { return nil }
        if members(of: organization) == nil { _ = await loadMembers(of: organization) }
        do {
            let page = try await api.history(team: team, task: task, before: before)
            return team == activeTeam?.id ? .success(page) : nil
        } catch {
            guard team == activeTeam?.id, !Task.isCancelled else { return nil }
            return .failure(WorkspaceError(message: await explainAccess(error)))
        }
    }

    /// For what only works online. Returns what went wrong, and reads the current state
    /// either way, because someone else may have made the change first.
    func changeTeam(_ change: (WorkspaceAPI, TeamTaskSync, UUID) async throws -> Void) async -> String? {
        guard let team = activeTeam?.id, let sync else { return nil }
        var problem: String?
        do { try await change(api, sync, team) } catch { problem = await explainAccess(error) }
        await syncTasks()
        return problem
    }

    func loadPeople() async { await sync?.loadPeople() }

    func loadRepositories() async {
        guard let team = activeTeam?.id, let list = try? await api.repositories(team: team), team == activeTeam?.id else { return }
        repositories = list
    }

    func shows(_ repository: Int) -> Bool { repositories?.contains { $0.id == repository } == true }

    /// These return what went wrong, for the view to show.
    func show(_ on: Bool, repository: Int) async -> String? {
        changingRepository = repository
        defer { changingRepository = nil }
        return await changePullRequests { team, _ in
            if on {
                let list = try await api.connect(team: team, repository: repository)
                if team == activeTeam?.id { repositories = list }
            } else {
                try await api.disconnect(team: team, repository: repository)
                if team == activeTeam?.id { repositories?.removeAll { $0.id == repository } }
            }
        }
    }

    /// Owners and admins make the server ask GitHub again, because they may have just
    /// changed what is shared. If GitHub is down, the last known list is shown.
    func loadGitHub() async -> String? {
        guard let organization = activeOrganization else { return nil }
        await loadRepositories()
        var problem: String?
        do {
            var latest = try await api.gitHub(organization: organization.id)
            if organization.canManage, !latest.accounts.isEmpty {
                do { latest = try await api.refreshGitHub(organization: organization.id) } catch let error as WorkspaceError { problem = error.message }
            }
            guard organization.id == activeOrganization?.id else { return nil }
            github = latest
            await loadRepositories()
        } catch { return Self.explain(error) }
        return problem
    }

    func connectGitHub() async -> String? {
        guard let organization = activeOrganization else { return nil }
        do {
            let page = try await api.startGitHub(organization: organization.id)
            guard page.isGitHubPage else { return "The server sent an unexpected address." }
            guard organization.id == activeOrganization?.id else { return nil }
            waitingForGitHub = true
            openPage(page)
        } catch { return Self.explain(error) }
        return nil
    }

    /// Ends when a new account appears, or when the link has expired.
    func waitForGitHub(every pause: Duration = .seconds(3)) async {
        let before = Set(github?.accounts.map(\.id) ?? []), organization = activeOrganization?.id
        let deadline = ContinuousClock.now + .seconds(15 * 60)
        while waitingForGitHub, let organization, ContinuousClock.now < deadline {
            do { try await Task.sleep(for: pause) } catch { return }
            guard let latest = try? await api.gitHub(organization: organization), organization == activeOrganization?.id, waitingForGitHub else { continue }
            if !Set(latest.accounts.map(\.id)).subtracting(before).isEmpty {
                github = latest
                waitingForGitHub = false
            }
        }
        waitingForGitHub = false
    }

    func disconnectGitHub(_ account: GitHubAccount) async -> String? {
        guard let organization = activeOrganization else { return nil }
        do { try await api.disconnectGitHub(organization: organization.id, account: account.id) } catch { return Self.explain(error) }
        await syncTasks()
        return await loadGitHub()
    }

    static func explain(_ error: Error) -> String {
        (error as? WorkspaceError)?.message ?? "Can’t reach the server. Try again when you’re online."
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
            return Self.explain(error)
        }
        await syncTasks()
        return nil
    }

    // MARK: - Inbox

    func refreshInbox() async {
        if hasInbox { await inbox.refresh() } else { inbox.reset() }
    }

    func follows(_ task: UUID) async -> Bool? {
        guard let team = activeTeam?.id else { return nil }
        return try? await api.follows(team: team, task: task)
    }

    func follow(_ on: Bool, task: UUID) async throws -> Bool {
        guard let team = activeTeam?.id else { return !on }
        return try await api.follow(on, team: team, task: task)
    }

    /// Opens a notification's task, in its own team. It syncs first, because a task that someone
    /// was just assigned may not be on this Mac yet.
    func open(_ item: TeamNotification) async {
        guard inbox.opening == nil, !busy else { return }
        inbox.opening = item.id
        defer { inbox.opening = nil }
        inbox.notice = nil
        guard await leaveOpenTask(for: item) else { return }
        if item.teamId != activeTeam?.id {
            await perform(.list, selecting: item.teamId)
            guard activeTeam?.id == item.teamId else { return }
            state.section = .inbox
        }
        // A sync that is under way may have started before the task existed.
        while sync?.running == true { try? await Task.sleep(for: .milliseconds(50)) }
        await syncTasks()
        guard activeTeam?.id == item.teamId, state.taskEdit == nil else { return }
        guard let task = store.tasks.first(where: { $0.id == item.taskId }) else {
            inbox.notice = connection == .offline ? "\(item.ticket) is not on this Mac yet. Try again when you’re online."
                : "\(item.ticket) could not be opened. It may have been deleted."
            return
        }
        state.openTask(task)
        await inbox.mark(item, read: true)
    }

    /// Whether the way is free. The editor asks about unsaved changes and keeps them until the
    /// person has decided, and then the notification can be opened again.
    private func leaveOpenTask(for item: TeamNotification) async -> Bool {
        guard let open = state.taskEdit else { return true }
        if open.id == item.taskId {
            await inbox.mark(item, read: true)
            return false
        }
        if state.taskDraftChanged {
            state.requestTaskClose()
            inbox.notice = "Save or discard your changes to the open task, then open \(item.ticket) again."
            return false
        }
        state.closeTask()
        // Sync leaves tasks alone until the editor is gone.
        for _ in 0..<40 where !store.editingTaskIds.isEmpty { try? await Task.sleep(for: .milliseconds(50)) }
        return state.taskEdit == nil
    }

    /// The other version is in a note, because the task now has the teammate's text.
    func openConflict() {
        guard let conflict = syncConflict else { return }
        syncConflict = nil
        show(note: conflict.noteID)
    }

    func openNoteConflict() {
        guard let conflict = noteConflict else { return }
        noteConflict = nil
        show(note: conflict.noteID)
    }

    private func show(note: UUID) {
        state.search = ""
        state.folderFilter = nil
        state.section = .notes
        if store.note(id: note) == nil { state.showingDeletedNotes = true }
        state.activeNoteId = note
    }

    /// The person may be reading the note that got a new ID.
    private func follow(_ old: UUID, _ new: UUID) {
        if state.activeNoteId == old { state.activeNoteId = new }
        if state.quickNoteId == old { state.quickNoteId = new }
    }

    private func projectRenamed(_ old: String, _ new: String) {
        if state.taskProject == old { state.taskProject = new }
    }

    func dismissUndoneEdit() { undoneEdit = nil }

    /// Waits a moment, so several quick edits are sent together.
    private func scheduleSync() {
        scheduledSync?.cancel()
        scheduledSync = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            await self?.syncTasks()
        }
    }

    func refresh() async {
        guard !busy, !refreshing, !onboarding, !needsSignIn else { return }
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

    /// Leaves the page that is open alone, so nobody loses an edit in progress.
    private func sessionEnded(_ error: Error) -> Bool {
        guard let signIn, (error as? WorkspaceError)?.status == 401 else { return false }
        signIn.end()
        connection = .unknown
        return true
    }

    private func failed(_ error: Error) {
        if sessionEnded(error) {
            message = SignIn.Problem.ended.message
            return
        }
        if let error = error as? WorkspaceError {
            message = error.message
            if !error.inputRejected { connection = .unknown }
        } else {
            if busy || state.section == .settings || (activeTeam != nil && connection != .offline) {
                message = signIn == nil ? "Can’t reach the local team API. Run make dev-backend and try again."
                    : "Can’t reach the Foglio server. Check your internet connection, then try again."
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
        noteSync?.stop()
        comments?.stop()
        (store.onTaskChange, store.onNoteChange) = (nil, nil)
        store = next
        sync = team.map { TeamTaskSync(store: next, team: $0, api: api) { [weak self] in self?.projectRenamed($0, $1) } }
        noteSync = team.map { TeamNoteSync(store: next, team: $0, api: api) { [weak self] in self?.follow($0, $1) } }
        comments = team.map { TeamComments(team: $0.id, folder: next.root, api: api) }
        if team != nil {
            next.onTaskChange = { [weak self] in self?.scheduleSync() }
            next.onNoteChange = { [weak self] in self?.scheduleSync() }
        }
        (syncProblem, syncConflict, undoneEdit, noteConflict, repositories) = (nil, nil, nil, nil, nil)
        (github, waitingForGitHub) = (nil, false)
        state.forgetDeletedTask(in: outgoing)
        state.resetForWorkspace(teamID: team?.id)
        activeTeam = team
        defaults.set(team?.id.uuidString, forKey: "activeTeam")
        if team != nil, signIn == nil { defaults.set(true, forKey: "teamsWithoutAccount") }
        defaults.set(true, forKey: "workspaceChosen")
        onboarding = false
    }
}
#endif
