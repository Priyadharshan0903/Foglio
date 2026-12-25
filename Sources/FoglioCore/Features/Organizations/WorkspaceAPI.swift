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
}

protocol WorkspaceAPI {
    func memberships(_ action: WorkspaceAction) async throws -> Memberships
    func invite(team: UUID) async throws -> String
}

struct WorkspaceError: LocalizedError, Decodable {
    enum CodingKeys: String, CodingKey { case message }
    var inputRejected = false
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
    private let credential: @Sendable () throws -> String
    private let session = URLSession(configuration: .ephemeral)
    private let port: UInt16

    override init() {
        port = 8788
        credential = { try DeviceCredential.readOrCreate() }
    }

    init(testPort: UInt16, credential: String) {
        self.port = testPort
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

    // Keep authorization headers and invitation bodies on loopback.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    private func request<T: Decodable>(_ path: String, _ fields: [String: String]? = nil) async throws -> T {
        let url = URL(string: "http://127.0.0.1:\(port)/v1/")!.appendingPathComponent(path)
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 7)
        request.setValue("Bearer " + (try credential()), forHTTPHeaderField: "Authorization")
        if let fields {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(fields)
        }
        let (data, response) = try await session.data(for: request, delegate: self)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            if var problem = try? JSONDecoder().decode(WorkspaceError.self, from: data) {
                problem.inputRejected = [400, 409].contains((response as? HTTPURLResponse)?.statusCode ?? 0)
                throw problem
            }
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }
}
#endif
