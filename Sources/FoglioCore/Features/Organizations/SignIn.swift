#if FOGLIO_DEV
import Foundation
import Observation

struct Account: Codable, Equatable {
    let name: String
    let email: String
}

@MainActor
protocol SignInService: AnyObject {
    /// The account from an earlier launch. Reading it must not need the network.
    var saved: Account? { get }
    /// Returns when the person is done in the browser. A cancelled call must throw
    /// and must not save anything.
    func signIn() async throws -> Account
    func signOut()
}

/// Who is using Foglio, and where they are in signing in.
@Observable @MainActor
final class SignIn {
    enum Problem: Error {
        case cancelled, offline, unavailable, notSaved, ended

        var message: String {
            switch self {
            case .cancelled: "Sign-in wasn’t finished, and nothing has changed. Try again when you’re ready."
            case .offline: "You’re offline. Connect to the internet, then sign in again."
            case .unavailable: "The sign-in service isn’t answering. Try again in a few minutes."
            case .notSaved: "Foglio couldn’t save your sign-in. Unlock your login keychain, then try again."
            case .ended: "Your session ended. Sign in again to sync your team’s tasks and notes. Your work is still on this Mac."
            }
        }
    }

    private(set) var account: Account?
    private(set) var waiting = false
    private(set) var problem: Problem?
    @ObservationIgnored private let service: SignInService
    @ObservationIgnored private var attempt: Task<Account, Error>?

    init(service: SignInService) {
        self.service = service
        account = service.saved
    }

    /// Starting again replaces the attempt in progress, so an old browser page cannot
    /// sign anyone in. Returns whether this attempt signed the person in.
    func start() async -> Bool {
        attempt?.cancel()
        let current = Task { try await service.signIn() }
        attempt = current
        (waiting, problem) = (true, nil)
        let result = await current.result
        guard attempt == current else { return false }
        (attempt, waiting) = (nil, false)
        switch result {
        case .success(let person):
            account = person
            return true
        case .failure(let error):
            problem = error as? Problem ?? (error is URLError ? .offline : .unavailable)
            return false
        }
    }

    func cancel() {
        attempt?.cancel()
        (attempt, waiting, problem) = (nil, false, nil)
    }

    /// The server no longer accepts this sign-in. Being offline is not a reason to call this.
    func end() {
        guard account != nil else { return }
        (account, problem) = (nil, .ended)
    }

    func signOut() {
        cancel()
        service.signOut()
        account = nil
    }
}

/// Stands in for the real service (#138), to try the pages in Foglio Dev without a provider.
/// It opens no browser and checks nothing.
final class ExampleSignIn: SignInService {
    static var ifRequested: SignIn? {
        ProcessInfo.processInfo.environment["FOGLIO_EXAMPLE_SIGN_IN"] == "1" ? SignIn(service: ExampleSignIn()) : nil
    }
    let saved: Account? = nil

    func signIn() async throws -> Account {
        try await Task.sleep(for: .seconds(4))
        return Account(name: "Maya Collins", email: "maya@example.com")
    }

    func signOut() {}
}
#endif
