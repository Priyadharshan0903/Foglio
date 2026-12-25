#if FOGLIO_DEV
import CryptoKit
import Foundation
@testable import FoglioCore

@MainActor
private final class MemoryVault: SignInVault {
    var data: Data?
    var locked = false
    func read() -> Data? { data }
    func write(_ data: Data) throws { if locked { throw CocoaError(.fileWriteUnknown) }; self.data = data }
    func delete() { data = nil }
}

/// Answers like a sign-in provider that uses each refresh token once.
@MainActor
private final class FixtureProvider {
    static let issuer = "https://accounts.example.com"
    var asked: [String: String] = [:]
    var claims: [String: Any] = [:]
    var person: [String: Any]?
    var callback: (_ state: String) -> String = { "com.priyadharshan.foglio.dev:/oauth/callback?code=good&state=\($0)" }
    var closed = false, offline = false
    var now = Date()
    var status = 200, tokenEndpoint = "https://accounts.example.com/token", discovered = issuer
    var exchanges = 0, refreshes = 0
    var revoked: [String] = []
    var valid = ""
    /// Runs while a refresh is on its way.
    var during: (() async -> Void)?

    private static func fields(_ text: String?) -> [String: String] {
        var parts = URLComponents(); parts.percentEncodedQuery = text
        return Dictionary(uniqueKeysWithValues: (parts.queryItems ?? []).map { ($0.name, $0.value ?? "") })
    }

    func browse(_ page: URL, _ scheme: String) async throws -> URL {
        asked = Self.fields(page.query(percentEncoded: true))
        asked["scheme"] = scheme
        if closed { throw SignIn.Problem.cancelled }
        return URL(string: callback(asked["state"]!))!
    }

    func fetch(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        if offline { throw URLError(.notConnectedToInternet) }
        let form = Self.fields(request.httpBody.map { String(decoding: $0, as: UTF8.self) })
        var status = 200, body: [String: Any] = [:]
        switch request.url!.path() {
        case "/.well-known/openid-configuration":
            body = ["issuer": discovered, "authorization_endpoint": "https://accounts.example.com/authorize?tenant=a", "token_endpoint": tokenEndpoint,
                    "userinfo_endpoint": "https://accounts.example.com/me", "revocation_endpoint": "https://accounts.example.com/revoke"]
        case "/token" where form["grant_type"] == "authorization_code":
            exchanges += 1
            let challenge = Data(SHA256.hash(data: Data(form["code_verifier", default: ""].utf8))).base64URL
            guard form["code"] == "good", challenge == asked["code_challenge"], form["redirect_uri"] == asked["redirect_uri"],
                  form["client_id"] == asked["client_id"], form["client_secret"] == nil else { status = 400; break }
            body = tokens(1)
            let all: [String: Any] = ["iss": Self.issuer, "sub": "maya", "aud": "foglio-mac", "exp": now.timeIntervalSince1970 + 300, "nonce": asked["nonce"]!]
            let payload = try JSONSerialization.data(withJSONObject: all.merging(claims) { $1 })
            body["id_token"] = "e30." + payload.base64URL + ".x"
        case "/token":
            refreshes += 1
            await during?()
            status = self.status
            guard status == 200 else { break }
            guard form["refresh_token"] == valid else { status = 400; break }
            body = tokens(refreshes + 1)
        case "/me":
            if let person { body = person } else { status = 404 }
        case "/revoke": revoked.append(form["token"] ?? "")
        default: status = 404
        }
        return (try JSONSerialization.data(withJSONObject: body), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }

    private func tokens(_ number: Int) -> [String: Any] {
        valid = "refresh-\(number)"
        return ["access_token": "access-\(number)", "refresh_token": valid, "token_type": "Bearer", "expires_in": 600]
    }
}

@MainActor
func webSignInTests() async {
    Check.suite("Signing in through the browser, refreshing and signing out") {}
    let suite = "FoglioWebSignIn-\(UUID())"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }

    let plist = ["FoglioSignInIssuer": FixtureProvider.issuer, "FoglioSignInClientID": "foglio-mac", "FoglioServerURL": "https://api.example.com"]
    let settings = SignInSettings { plist[$0] }!
    Check.equal(settings.server.absoluteString, "https://api.example.com", "the settings name the server")
    Check.expect(SignInSettings { plist.filter { $0.key != "FoglioServerURL" }[$0] }?.server == SignInSettings.localServer, "without a server, it is the one on this Mac")
    Check.expect(SignInSettings { _ in nil } == nil, "without settings, Foglio uses the device key")
    for (key, value) in [("FoglioSignInIssuer", "http://accounts.example.com"), ("FoglioServerURL", "http://api.example.com"), ("FoglioServerURL", "https://me@api.example.com"),
                         ("FoglioSignInClientID", "")] {
        Check.expect(SignInSettings { plist.merging([key: value]) { $1 }[$0] } == nil, "unsafe or missing setting is refused: \(value)")
    }

    let provider = FixtureProvider(), vault = MemoryVault()
    func launch() -> WebSignIn {
        WebSignIn(settings: settings, vault: vault, defaults: defaults, browse: provider.browse, fetch: provider.fetch, now: { provider.now })
    }
    func problem(_ service: WebSignIn) async -> SignIn.Problem? {
        let signIn = SignIn(service: service)
        _ = await signIn.start()
        return signIn.problem
    }
    func status(_ service: WebSignIn) async -> Int? {
        do { _ = try await service.accessToken(); return nil } catch { return (error as? WorkspaceError)?.status ?? 0 }
    }
    func settle() async { for _ in 0..<20 { await Task.yield() }; try? await Task.sleep(for: .milliseconds(5)) }

    let service = launch()
    Check.equal(await status(service), 401, "nobody is signed in at first")
    provider.claims = ["name": "Maya Collins", "email": "maya@example.com"]
    let account = try? await service.signIn()
    Check.equal(account, Account(name: "Maya Collins", email: "maya@example.com"), "signing in gives the person's name and email")
    Check.expect(provider.asked["response_type"] == "code" && provider.asked["code_challenge_method"] == "S256" && provider.asked["tenant"] == "a"
                 && provider.asked["scheme"] == "com.priyadharshan.foglio.dev" && provider.asked["redirect_uri"] == "com.priyadharshan.foglio.dev:/oauth/callback",
                 "the page is asked for a code with PKCE")
    Check.equal(provider.asked["prompt"], "consent", "a refresh token is asked for, without forcing a password")
    Check.equal(try? await service.accessToken(), "access-1", "the access token is used until it runs out")
    let first = (provider.asked["state"], provider.asked["nonce"], provider.asked["code_challenge"])
    Check.expect(launch().saved == account, "a relaunch keeps the person signed in")
    let text = defaults.dictionaryRepresentation().description
    Check.expect(!text.contains("access-1") && !text.contains("refresh-1"), "tokens are never in preferences")

    provider.now += 595
    async let one = service.accessToken()
    async let two = service.accessToken()
    let both = [try? await one, try? await two]
    Check.expect(both == ["access-2", "access-2"] && provider.refreshes == 1, "two requests share one refresh")
    let saved = String(decoding: vault.data ?? Data(), as: UTF8.self)
    Check.expect(saved.contains("refresh-2") && !saved.contains("refresh-1"), "the new refresh token replaces the used one")

    provider.now += 595
    provider.offline = true
    Check.equal(await status(service), 0, "being offline is not a refused session")
    provider.offline = false
    provider.status = 503
    Check.equal(await status(service), 0, "nor is a provider that is down")
    Check.expect(service.saved == account, "and the person stays signed in")
    provider.status = 200
    vault.locked = true
    Check.equal(try? await service.accessToken(), "access-\(provider.refreshes + 1)", "a locked keychain does not lose a refreshed session")
    vault.locked = false

    provider.now += 595
    provider.during = { service.signOut() }
    Check.equal(await status(service), 401, "signing out wins over a refresh on its way")
    provider.during = nil
    await settle()
    Check.expect(vault.data == nil && launch().saved == nil && provider.revoked.count == 2, "signing out removes the tokens and revokes them")

    Check.equal(try? await service.signIn(), account, "someone who signed out can sign in again")
    Check.equal(provider.asked["prompt"], "login consent", "after signing out, the page asks who is signing in")
    Check.expect(first.0 != provider.asked["state"] && first.1 != provider.asked["nonce"] && first.2 != provider.asked["code_challenge"], "each attempt has its own secrets")
    _ = try? await service.signIn()
    Check.equal(provider.asked["prompt"], "consent", "and only once")

    provider.now += 595
    provider.status = 400
    Check.equal(await status(service), 401, "a refused refresh ends the session")
    Check.expect(vault.data == nil && service.saved == nil, "and removes it from the keychain")
    provider.status = 200

    let good = provider.callback
    for (name, answer) in [("a wrong state", { _ in "com.priyadharshan.foglio.dev:/oauth/callback?code=good&state=other" }),
                           ("a missing code", { "com.priyadharshan.foglio.dev:/oauth/callback?state=\($0)" }),
                           ("two codes", { "com.priyadharshan.foglio.dev:/oauth/callback?code=good&code=bad&state=\($0)" }),
                           ("another address", { "com.priyadharshan.foglio.dev:/other?code=good&state=\($0)" }),
                           ("another provider", { "com.priyadharshan.foglio.dev:/oauth/callback?code=good&iss=https%3A%2F%2Fother.example&state=\($0)" }),
                           ("an error", { "com.priyadharshan.foglio.dev:/oauth/callback?error=server_error&state=\($0)" })] as [(String, (String) -> String)] {
        let before = provider.exchanges
        provider.callback = answer
        let result = await problem(service)
        Check.expect(result == .unavailable && provider.exchanges == before && vault.data == nil, "\(name) in the answer is refused")
    }
    provider.callback = { "com.priyadharshan.foglio.dev:/oauth/callback?error=access_denied&state=\($0)" }
    Check.equal(await problem(service), .cancelled, "saying no on the page is a cancelled sign-in")
    provider.callback = { "com.priyadharshan.foglio.dev:/oauth/callback?code=used&state=\($0)" }
    Check.equal(await problem(service), .unavailable, "a refused code is a failed sign-in")
    provider.callback = good
    provider.closed = true
    Check.equal(await problem(service), .cancelled, "closing the browser is a cancelled sign-in")
    provider.closed = false

    let claims = provider.claims
    for (name, wrong) in [("issuer", ["iss": "https://other.example"]), ("audience", ["aud": "other"]), ("nonce", ["nonce": "other"]), ("expiry", ["exp": 1]),
                          ("authorized party", ["aud": ["foglio-mac", "other"], "azp": "other"])] as [(String, [String: Any])] {
        provider.claims = claims.merging(wrong) { $1 }
        let result = await problem(service)
        Check.expect(result == .unavailable && vault.data == nil, "an ID token with the wrong \(name) is refused")
    }
    provider.claims = [:]
    provider.person = ["sub": "maya", "name": "Maya from her profile", "email": "maya@example.com"]
    Check.equal((try? await service.signIn())?.name, "Maya from her profile", "a missing name comes from the profile")
    provider.person = ["sub": "someone else", "name": "Theo"]
    Check.equal((try? await service.signIn())?.name, "Your account", "but never from someone else's profile")
    provider.claims = ["email": "maya@example.com"]
    provider.person = nil
    Check.equal(try? await service.signIn(), Account(name: "maya@example.com", email: ""), "without a name, the email stands in")
    service.signOut()
    vault.locked = true
    Check.equal(await problem(service), .notSaved, "a locked keychain says so")
    Check.expect(service.saved == nil, "and signs nobody in")
    vault.locked = false

    provider.discovered = "https://other.example"
    Check.equal(await problem(launch()), .unavailable, "a provider that names another issuer is refused")
    (provider.discovered, provider.tokenEndpoint) = (FixtureProvider.issuer, "http://accounts.example.com/token")
    Check.equal(await problem(launch()), .unavailable, "a token address without https is refused")
    provider.offline = true
    Check.equal(await problem(launch()), .offline, "signing in offline says so")

    let expired = LocalWorkspaceAPI(server: URL(string: "http://127.0.0.1:9")!) { try await service.accessToken() }
    do { _ = try await expired.memberships(.list); Check.expect(false, "a request without a session must fail") } catch {
        Check.equal((error as? WorkspaceError)?.status, 401, "without a session, nothing is sent to the server")
    }
}
#endif
