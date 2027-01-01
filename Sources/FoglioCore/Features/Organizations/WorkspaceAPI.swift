#if FOGLIO_DEV
import Foundation
import Security

struct Organization: Decodable, Identifiable, Equatable {
    let id: UUID
    let name: String
    let role: String
    let teams: [WorkspaceTeam]
    var canManage: Bool { role == "owner" || role == "admin" }
}

struct WorkspaceTeam: Decodable, Identifiable, Equatable {
    let id: UUID
    let name: String
    let ticketKey: String
}

struct Memberships: Decodable {
    let organizations: [Organization]
    let selectedTeamId: UUID?
}

enum WorkspaceAction {
    case list
    case create(organization: String, team: String, key: String)
    case addTeam(organization: UUID, team: String, key: String)
    case join(code: String)
    case renameOrganization(UUID, name: String)
    case renameTeam(UUID, name: String)
    case leaveOrganization(UUID)
    case leaveTeam(UUID)
}

protocol WorkspaceAPI: TeamTaskAPI, TeamStatusAPI, TeamPlanAPI, TeamNoteAPI, TaskCommentAPI, InboxAPI {
    func memberships(_ action: WorkspaceAction) async throws -> Memberships
    func invite(team: UUID) async throws -> String
    func members(organization: UUID) async throws -> [OrganizationMember]
    func changeRole(organization: UUID, member: UUID, to role: String) async throws
    func removeMember(organization: UUID, member: UUID) async throws
    func addMember(team: UUID, member: UUID) async throws
    func removeMember(team: UUID, member: UUID) async throws
    func history(team: UUID, task: UUID, before: Int?) async throws -> TaskHistory
    func repositories(team: UUID) async throws -> [TeamRepository]
    func connect(team: UUID, repository: Int) async throws -> [TeamRepository]
    func disconnect(team: UUID, repository: Int) async throws
    func gitHub(organization: UUID) async throws -> GitHubConnection
    func refreshGitHub(organization: UUID) async throws -> GitHubConnection
    func startGitHub(organization: UUID) async throws -> URL
    func disconnectGitHub(organization: UUID, account: Int) async throws
}

struct GitHubConnection: Decodable, Equatable {
    /// False when the server has no GitHub App.
    let available: Bool
    let accounts: [GitHubAccount]
}

struct GitHubAccount: Decodable, Identifiable, Equatable {
    let id: Int
    let name: String
    let suspended: Bool
    let settingsUrl: String
    /// Empty for people who cannot choose repositories.
    let repositories: [SharedRepository]
    var settingsPage: URL? { URL(string: settingsUrl).flatMap { $0.isGitHubPage ? $0 : nil } }
}

struct SharedRepository: Decodable, Identifiable, Equatable {
    enum CodingKeys: String, CodingKey { case id, name, isPrivate = "private" }
    let id: Int
    let name: String
    let isPrivate: Bool
}

struct TeamRepository: Decodable, Identifiable, Equatable {
    let id: Int
    let name: String
}

struct WorkspaceError: LocalizedError, Decodable {
    enum CodingKeys: String, CodingKey { case message }
    var inputRejected = false
    var status = 0
    let message: String
    var errorDescription: String? { message }
}

/// Local development only. The device key is independent of the library,
/// so exporting or importing a Foglio archive never transfers membership.
private enum DeviceCredential {
    static func readOrCreate() throws -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.priyadharshan.foglio.dev",
            kSecAttrAccount as String: "local-workspaces"
        ]
        var lookup = query
        lookup[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &result)
        let failure = WorkspaceError(message: "Unlock your login keychain and allow Foglio Dev access, then try again.")
        let data: Data
        if status == errSecItemNotFound {
            var bytes = [UInt8](repeating: 0, count: 32)
            guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { throw failure }
            data = Data(bytes)
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw failure }
        } else {
            guard status == errSecSuccess, let existing = result as? Data, existing.count == 32 else { throw failure }
            data = existing
        }
        return data.map { String(format: "%02x", $0) }.joined()
    }
}

final class LocalWorkspaceAPI: NSObject, WorkspaceAPI, URLSessionTaskDelegate {
    private let credential: () async throws -> String
    private let session = URLSession(configuration: .ephemeral)
    private let server: URL

    /// The device key only ever goes to the server on this Mac.
    override init() {
        server = SignInSettings.localServer
        credential = { try DeviceCredential.readOrCreate() }
    }

    init(server: URL, accessToken: @escaping () async throws -> String) {
        self.server = server
        credential = accessToken
    }

    init(testPort: UInt16, credential: String) {
        server = URL(string: "http://127.0.0.1:\(testPort)")!
        self.credential = { credential }
    }

    func memberships(_ action: WorkspaceAction) async throws -> Memberships {
        switch action {
        case .list:
            return try await request("orgs")
        case let .create(name, team, key):
            return try await request("orgs", ["organizationName": name].merging(teamFields(team, key)) { $1 })
        case let .addTeam(id, team, key):
            return try await request("orgs/\(id)/teams", teamFields(team, key))
        case let .join(code):
            return try await request("invites/accept", ["code": code])
        case let .renameOrganization(id, name):
            return try await request("orgs/\(id)", ["name": name], method: "PATCH")
        case let .renameTeam(id, name):
            return try await request("teams/\(id)", ["name": name], method: "PATCH")
        case let .leaveOrganization(id):
            return try await request("orgs/\(id)/membership", method: "DELETE")
        case let .leaveTeam(id):
            return try await request("teams/\(id)/membership", method: "DELETE")
        }
    }

    // Without a key, the server picks one that no other team in the organization uses.
    private func teamFields(_ team: String, _ key: String) -> [String: String] {
        key.isEmpty ? ["teamName": team] : ["teamName": team, "ticketKey": key]
    }

    func invite(team: UUID) async throws -> String {
        struct Invite: Decodable { let code: String }
        let invite: Invite = try await request("teams/\(team)/invites", [:])
        return invite.code
    }

    func members(organization: UUID) async throws -> [OrganizationMember] {
        try await members(at: "orgs/\(organization)/members")
    }

    func members(team: UUID) async throws -> [OrganizationMember] {
        try await members(at: "teams/\(team)/members")
    }

    private func members(at path: String) async throws -> [OrganizationMember] {
        struct Directory: Decodable { let members: [OrganizationMember] }
        return try TeamChanges.decoder.decode(Directory.self, from: await send("GET", path)).members
    }

    func changeRole(organization: UUID, member: UUID, to role: String) async throws {
        _ = try await send("PATCH", "orgs/\(organization)/members/\(member)", body: JSONEncoder().encode(["role": role]))
    }

    func removeMember(organization: UUID, member: UUID) async throws {
        _ = try await send("DELETE", "orgs/\(organization)/members/\(member)")
    }

    func addMember(team: UUID, member: UUID) async throws {
        _ = try await send("PUT", "teams/\(team)/members/\(member)")
    }

    func removeMember(team: UUID, member: UUID) async throws {
        _ = try await send("DELETE", "teams/\(team)/members/\(member)")
    }

    // Authorization headers and invitation bodies go only to the server they are meant for.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func statuses(team: UUID) async throws -> [TaskBoardStatus] {
        try JSONDecoder().decode(TeamStatuses.self, from: await send("GET", "teams/\(team)/statuses")).list
    }

    func changes(team: UUID, after cursor: Int) async throws -> TeamChanges {
        let data = try await send("GET", "teams/\(team)/changes", query: [URLQueryItem(name: "after", value: String(cursor))]
            + TeamChanges.kinds.map { URLQueryItem(name: "kind", value: $0) })
        return try TeamChanges.decoder.decode(TeamChanges.self, from: data)
    }

    func createTask(team: UUID, id: UUID, fields: [String: Any]) async throws -> TeamTask {
        let body = try JSONSerialization.data(withJSONObject: fields.merging(["id": id.uuidString]) { $1 })
        return try TeamChanges.decoder.decode(TeamTask.self, from: await write("POST", "teams/\(team)/tasks", body))
    }

    func updateTask(team: UUID, id: UUID, fields: [String: Any]) async throws -> TeamTask {
        let body = try JSONSerialization.data(withJSONObject: fields)
        return try TeamChanges.decoder.decode(TeamTask.self, from: await write("PATCH", "teams/\(team)/tasks/\(id)", body))
    }

    func deleteTask(team: UUID, id: UUID) async throws {
        _ = try await write("DELETE", "teams/\(team)/tasks/\(id)", nil)
    }

    func linkPullRequest(team: UUID, task: UUID, url: String) async throws -> TeamTask {
        let body = try JSONEncoder().encode(["url": url])
        return try TeamChanges.decoder.decode(TeamTask.self, from: await write("POST", "teams/\(team)/tasks/\(task)/pull-requests", body))
    }

    func unlinkPullRequest(team: UUID, task: UUID, _ pullRequest: TaskPullRequest) async throws {
        _ = try await write("DELETE", "teams/\(team)/tasks/\(task)/pull-requests/\(pullRequest.repositoryId)/\(pullRequest.number)", nil)
    }

    func history(team: UUID, task: UUID, before: Int?) async throws -> TaskHistory {
        let data = try await send("GET", "teams/\(team)/tasks/\(task)/history", query: before.map { [URLQueryItem(name: "before", value: String($0))] } ?? [])
        return try TeamChanges.decoder.decode(TaskHistory.self, from: data)
    }

    private struct Repositories: Decodable { let repositories: [TeamRepository] }

    func repositories(team: UUID) async throws -> [TeamRepository] {
        let list: Repositories = try await request("teams/\(team)/repositories")
        return list.repositories
    }

    // The server also loads recent pull requests from GitHub before it answers.
    func connect(team: UUID, repository: Int) async throws -> [TeamRepository] {
        let data = try await send("PUT", "teams/\(team)/repositories/\(repository)", timeout: 20)
        return try JSONDecoder().decode(Repositories.self, from: data).repositories
    }

    func gitHub(organization: UUID) async throws -> GitHubConnection { try await request("orgs/\(organization)/github") }

    func refreshGitHub(organization: UUID) async throws -> GitHubConnection {
        try JSONDecoder().decode(GitHubConnection.self, from: await send("POST", "orgs/\(organization)/github/refresh", timeout: 20))
    }

    func startGitHub(organization: UUID) async throws -> URL {
        struct Link: Decodable { let url: URL }
        return try JSONDecoder().decode(Link.self, from: await send("POST", "orgs/\(organization)/github/connect")).url
    }

    func disconnectGitHub(organization: UUID, account: Int) async throws {
        _ = try await send("DELETE", "orgs/\(organization)/github/\(account)")
    }

    func disconnect(team: UUID, repository: Int) async throws {
        _ = try await send("DELETE", "teams/\(team)/repositories/\(repository)")
    }

    private func write(_ method: String, _ path: String, _ body: Data?) async throws -> Data {
        try await send(method, path, body: body, headers: ["Idempotency-Key": UUID().uuidString])
    }

    private func request<T: Decodable>(_ path: String, _ fields: [String: String]? = nil, method: String? = nil) async throws -> T {
        let data = try await send(method ?? (fields == nil ? "GET" : "POST"), path, body: fields.map { try JSONEncoder().encode($0) })
        return try JSONDecoder().decode(T.self, from: data)
    }

    func send(_ method: String, _ path: String, query: [URLQueryItem] = [], body: Data? = nil,
                      headers: [String: String] = [:], timeout: TimeInterval = 7) async throws -> Data {
        var url = server.appendingPathComponent("v1").appendingPathComponent(path)
        if !query.isEmpty { url.append(queryItems: query) }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = method
        request.setValue("Bearer " + (try await credential()), forHTTPHeaderField: "Authorization")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        let (data, response) = try await session.data(for: request, delegate: self)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 || status == 204 else {
            if var problem = try? JSONDecoder().decode(WorkspaceError.self, from: data) {
                problem.inputRejected = [400, 409].contains(status)
                problem.status = status
                throw problem
            }
            throw URLError(.badServerResponse)
        }
        return data
    }
}
#endif
