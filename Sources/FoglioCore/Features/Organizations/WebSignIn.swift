#if FOGLIO_DEV
import AuthenticationServices
import CryptoKit
import Foundation
import Security

/// Where Foglio Dev signs people in and keeps their teams. `scripts/bundle.sh` writes
/// these into the app. Without them, Foglio uses the server on this Mac and a device key.
struct SignInSettings: Equatable {
    static let localServer = URL(string: "http://127.0.0.1:8788")!
    let issuer: String
    let clientID: String
    let server: URL
    /// A reverse-DNS scheme, which providers require from native apps.
    let redirect = "com.priyadharshan.foglio.dev:/oauth/callback"

    static let bundled = SignInSettings { Bundle.main.object(forInfoDictionaryKey: $0) as? String }

    init?(_ value: (String) -> String?) {
        guard let issuer = value("FoglioSignInIssuer"), URL(string: issuer)?.isSecure == true,
              let clientID = value("FoglioSignInClientID"), !clientID.isEmpty else { return nil }
        let server = value("FoglioServerURL").map { URL(string: $0) } ?? Self.localServer
        guard let server, server.isSecure else { return nil }
        (self.issuer, self.clientID, self.server) = (issuer, clientID, server)
    }
}

extension URL {
    /// Plain http is fine only on this Mac, where nobody else can read it.
    var isSecure: Bool {
        guard let host = host(), !host.isEmpty, user == nil else { return false }
        return scheme == "https" || (scheme == "http" && ["127.0.0.1", "localhost", "::1"].contains(host))
    }
}

@MainActor
protocol SignInVault {
    func read() -> Data?
    func write(_ data: Data) throws
    func delete()
}

/// Signs in through the browser with the authorization code flow and PKCE, so Foglio
/// never sees a password. The app is public, and so has no client secret.
@MainActor
final class WebSignIn: SignInService {
    typealias Browse = (_ page: URL, _ scheme: String) async throws -> URL
    typealias Fetch = (URLRequest) async throws -> (Data, HTTPURLResponse)

    private struct Session: Codable {
        let issuer: String
        let clientID: String
        let access: String
        let refresh: String?
        let expires: Date
        let account: Account
    }

    private struct Provider: Decodable {
        let issuer: String
        let authorizationEndpoint: URL
        let tokenEndpoint: URL
        let userinfoEndpoint: URL?
        let revocationEndpoint: URL?
        var isSecure: Bool {
            [authorizationEndpoint, tokenEndpoint, userinfoEndpoint, revocationEndpoint].compactMap { $0 }.allSatisfy(\.isSecure)
        }
    }

    private struct Tokens: Decodable {
        let accessToken: String
        let tokenType: String
        let expiresIn: Double?
        let refreshToken: String?
        let idToken: String?
    }

    private struct Refusal: Error { let status: Int }

    private let settings: SignInSettings
    private let vault: SignInVault
    private let defaults: UserDefaults
    private let browse: Browse
    private let fetch: Fetch
    private let now: () -> Date
    private var session: Session?
    private var provider: Provider?
    private var refreshing: Task<String, Error>?
    /// Changes with every sign-in and sign-out, so a late refresh cannot undo one.
    private var generation = 0

    init(settings: SignInSettings, vault: SignInVault, defaults: UserDefaults, browse: @escaping Browse,
         fetch: @escaping Fetch, now: @escaping () -> Date = Date.init) {
        (self.settings, self.vault, self.defaults) = (settings, vault, defaults)
        (self.browse, self.fetch, self.now) = (browse, fetch, now)
        session = vault.read().flatMap { try? JSONDecoder().decode(Session.self, from: $0) }
        if session?.issuer != settings.issuer || session?.clientID != settings.clientID { session = nil }
    }

    var saved: Account? { session?.account }

    func signIn() async throws -> Account {
        let provider = try await discover()
        let verifier = Self.secret(), state = Self.secret(), nonce = Self.secret()
        var query = ["response_type": "code", "client_id": settings.clientID, "redirect_uri": settings.redirect,
                     "scope": "openid profile email offline_access", "state": state, "nonce": nonce, "code_challenge_method": "S256",
                     "code_challenge": Data(SHA256.hash(data: Data(verifier.utf8))).base64URL]
        // Providers may leave out the refresh token unless consent is asked for. After signing
        // out, "login" also asks for the account, because the browser may still know the old one.
        query["prompt"] = defaults.bool(forKey: Self.askAgain) ? "login consent" : "consent"
        var page = URLComponents(url: provider.authorizationEndpoint, resolvingAgainstBaseURL: false)!
        page.percentEncodedQuery = [page.percentEncodedQuery, Self.form(query)].compactMap { $0 }.joined(separator: "&")
        let answer = try await browse(page.url!, String(settings.redirect.prefix { $0 != ":" }))
        try Task.checkCancellation()
        let code = try self.code(in: answer, state: state)
        let tokens = try await exchange(["grant_type": "authorization_code", "code": code, "redirect_uri": settings.redirect,
                                         "code_verifier": verifier], at: provider)
        let account = try await account(tokens, nonce: nonce, provider: provider)
        try Task.checkCancellation()
        let next = session(tokens, account: account, refresh: tokens.refreshToken)
        try save(next)
        generation += 1
        session = next
        defaults.removeObject(forKey: Self.askAgain)
        return account
    }

    /// Being offline signs nobody out, so this forgets the session only when the provider refuses it.
    func accessToken() async throws -> String {
        guard let session else { throw Self.ended }
        if session.expires.timeIntervalSince(now()) > 30 { return session.access }
        if let refreshing { return try await refreshing.value }
        let task = Task {
            defer { refreshing = nil }
            return try await refresh(session)
        }
        refreshing = task
        return try await task.value
    }

    func signOut() {
        let token = session?.refresh ?? session?.access
        forget()
        defaults.set(true, forKey: Self.askAgain)
        if let token { Task { await revoke(token) } }
    }

    private static let askAgain = "askForAccount"
    private static var ended: WorkspaceError { WorkspaceError(status: 401, message: SignIn.Problem.ended.message) }

    private func forget() {
        generation += 1
        session = nil
        vault.delete()
    }

    /// Each refresh token works once. The new one is saved before anything uses it, and
    /// only one refresh runs at a time.
    private func refresh(_ old: Session) async throws -> String {
        guard let token = old.refresh else { forget(); throw Self.ended }
        let started = generation
        let provider: Provider, tokens: Tokens
        do { provider = try await discover() } catch is Refusal { throw URLError(.badServerResponse) }
        do {
            tokens = try await exchange(["grant_type": "refresh_token", "refresh_token": token], at: provider)
        } catch let refusal as Refusal where refusal.status == 400 || refusal.status == 401 {
            if generation == started { forget() }
            guard let session else { throw Self.ended }
            return session.access
        } catch is Refusal { throw URLError(.badServerResponse) }
        guard generation == started else {
            if let unused = tokens.refreshToken { Task { await revoke(unused) } }
            guard let session else { throw Self.ended }
            return session.access
        }
        let next = session(tokens, account: old.account, refresh: tokens.refreshToken ?? token)
        session = next
        // The old token no longer works, so a locked keychain must not lose the new one.
        try? save(next)
        return next.access
    }

    private func session(_ tokens: Tokens, account: Account, refresh: String?) -> Session {
        Session(issuer: settings.issuer, clientID: settings.clientID, access: tokens.accessToken, refresh: refresh,
                expires: now().addingTimeInterval(tokens.expiresIn ?? 300), account: account)
    }

    private func save(_ session: Session) throws {
        do { try vault.write(JSONEncoder().encode(session)) } catch { throw SignIn.Problem.notSaved }
    }

    private func revoke(_ token: String) async {
        guard let page = try? await discover().revocationEndpoint else { return }
        _ = try? await fetch(post(["token": token, "client_id": settings.clientID], to: page))
    }

    private func discover() async throws -> Provider {
        if let provider { return provider }
        let base = settings.issuer.hasSuffix("/") ? String(settings.issuer.dropLast()) : settings.issuer
        let found: Provider = try await json(URLRequest(url: URL(string: base + "/.well-known/openid-configuration")!))
        guard found.issuer == settings.issuer, found.isSecure else { throw SignIn.Problem.unavailable }
        provider = found
        return found
    }

    private func code(in answer: URL, state: String) throws -> String {
        let parts = URLComponents(url: answer, resolvingAgainstBaseURL: false)
        let items = Dictionary((parts?.queryItems ?? []).map { ($0.name, [$0.value ?? ""]) }, uniquingKeysWith: +)
        guard answer.absoluteString.prefix(while: { $0 != "?" }) == settings.redirect, items["state"] == [state],
              items["iss"] == nil || items["iss"] == [settings.issuer] else { throw SignIn.Problem.unavailable }
        if let error = items["error"] { throw error == ["access_denied"] ? SignIn.Problem.cancelled : .unavailable }
        guard let code = items["code"], code.count == 1, !code[0].isEmpty else { throw SignIn.Problem.unavailable }
        return code[0]
    }

    private func exchange(_ fields: [String: String], at provider: Provider) async throws -> Tokens {
        let tokens: Tokens = try await json(post(fields.merging(["client_id": settings.clientID]) { $1 }, to: provider.tokenEndpoint))
        guard tokens.tokenType.lowercased() == "bearer", !tokens.accessToken.isEmpty else { throw SignIn.Problem.unavailable }
        return tokens
    }

    /// The ID token came straight from the provider over https, so its signature needs no
    /// second check. The Foglio server checks the access token itself.
    private func account(_ tokens: Tokens, nonce: String, provider: Provider) async throws -> Account {
        struct Audience: Decodable {
            let names: [String]
            init(from decoder: Decoder) throws {
                let value = try decoder.singleValueContainer()
                names = try (try? value.decode([String].self)) ?? [value.decode(String.self)]
            }
        }
        struct Claims: Decodable {
            let iss: String, sub: String, aud: Audience, exp: Double
            let azp: String?, nonce: String?, name: String?, email: String?
        }
        struct Person: Decodable { let sub: String; let name: String?; let email: String? }
        let parts = (tokens.idToken ?? "").split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, let data = Data(base64URL: String(parts[1])), let claims = try? JSONDecoder().decode(Claims.self, from: data),
              claims.iss == settings.issuer, claims.aud.names.contains(settings.clientID), claims.aud.names.count == 1 || claims.azp == settings.clientID,
              claims.nonce == nonce, claims.exp > now().timeIntervalSince1970 - 60, !claims.sub.isEmpty else { throw SignIn.Problem.unavailable }
        var (name, email) = (claims.name ?? "", claims.email ?? "")
        if name.isEmpty || email.isEmpty, let page = provider.userinfoEndpoint {
            var request = URLRequest(url: page)
            request.setValue("Bearer " + tokens.accessToken, forHTTPHeaderField: "Authorization")
            if let person: Person = try? await json(request), person.sub == claims.sub {
                if name.isEmpty { name = person.name ?? "" }
                if email.isEmpty { email = person.email ?? "" }
            }
        }
        return Account(name: name.isEmpty ? (email.isEmpty ? "Your account" : email) : name, email: name.isEmpty ? "" : email)
    }

    private func post(_ fields: [String: String], to page: URL) -> URLRequest {
        var request = URLRequest(url: page)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(Self.form(fields).utf8)
        return request
    }

    private func json<T: Decodable>(_ request: URLRequest) async throws -> T {
        var request = request
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await fetch(request)
        guard response.statusCode == 200 else { throw Refusal(status: response.statusCode) }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(T.self, from: data)
    }

    private static func form(_ fields: [String: String]) -> String {
        let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return fields.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: plain)!)" }.joined(separator: "&")
    }

    private static func secret() -> String { SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }.base64URL }
}

extension Data {
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    init?(base64URL text: String) {
        let plain = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        self.init(base64Encoded: plain + String(repeating: "=", count: (4 - plain.count % 4) % 4))
    }
}

extension WebSignIn {
    convenience init(settings: SignInSettings) {
        self.init(settings: settings, vault: KeychainVault(), defaults: .standard, browse: { try await BrowserPage().open($0, scheme: $1) },
                  fetch: PlainFetch().callAsFunction)
    }
}

/// Never follows a redirect, which could carry a token somewhere else.
private final class PlainFetch: NSObject, URLSessionTaskDelegate {
    private let session = URLSession(configuration: .ephemeral)

    func callAsFunction(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request, delegate: self)
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, response)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// Only for this Mac, and never part of a library, export or preference.
private struct KeychainVault: SignInVault {
    private let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                        kSecAttrService as String: "com.priyadharshan.foglio.dev", kSecAttrAccount as String: "sign-in"]

    func read() -> Data? {
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query.merging([kSecReturnData as String: true]) { $1 } as CFDictionary, &result)
        return status == errSecSuccess ? result as? Data : nil
    }

    func write(_ data: Data) throws {
        let value = [kSecValueData as String: data]
        var status = SecItemUpdate(query as CFDictionary, value as CFDictionary)
        if status == errSecItemNotFound {
            let access = [kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
            status = SecItemAdd(query.merging(value) { $1 }.merging(access) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }

    func delete() { SecItemDelete(query as CFDictionary) }
}

/// One visit to the sign-in page. Closing the page, or cancelling the task, ends it.
@MainActor
private final class BrowserPage: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?
    private var waiting: CheckedContinuation<URL, Error>?

    func open(_ page: URL, scheme: String) async throws -> URL {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                waiting = continuation
                guard !Task.isCancelled else { return finish(.failure(CancellationError())) }
                // The system may answer on any thread.
                let session = ASWebAuthenticationSession(url: page, callbackURLScheme: scheme) { @Sendable url, error in
                    Task { @MainActor in
                        if let url { return self.finish(.success(url)) }
                        let closed = (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin
                        self.finish(.failure(closed ? SignIn.Problem.cancelled : .unavailable))
                    }
                }
                session.presentationContextProvider = self
                self.session = session
                if !session.start() { finish(.failure(SignIn.Problem.unavailable)) }
            }
        } onCancel: {
            Task { @MainActor in
                self.session?.cancel()
                self.finish(.failure(CancellationError()))
            }
        }
    }

    private func finish(_ result: Result<URL, Error>) {
        waiting?.resume(with: result)
        (waiting, session) = (nil, nil)
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        NSApp.keyWindow ?? NSApp.windows.first { $0.isVisible } ?? ASPresentationAnchor()
    }
}
#endif
