import Foundation
import Testing
@testable import CLPR

/// Signing in, keeping the session fresh, and ending it.
extension StubbedTests { @Suite @MainActor struct AccountTests {
    private let account = Account(
        id: UUID(), username: "viewer", displayName: "Viewer", avatarUrl: nil, bio: nil, karmaPoints: 1,
        role: "user", accountType: "member"
    )
    private let me = #"{"id": "00000000-0000-4000-8000-000000000009", "username": "viewer", "display_name": "Viewer", "role": "user"}"#
    private let renewed = #"{"access_token": "new-access", "refresh_token": "new-refresh"}"#

    @Test func sendsTheAccountWithEachRequest() async throws {
        let api = client([.init(status: 200, body: me)], signedInFor: 600)
        _ = try await api.account()
        #expect(StubURLProtocol.requests.map(\.token) == ["Bearer old-access"])
    }

    @Test func refreshesOnceBeforeTheTokenExpires() async throws {
        let api = client([
            .init(route: "POST auth/refresh", status: 200, body: renewed), .init(status: 200, body: me),
        ], signedInFor: 5)
        async let first = api.account()
        async let second = api.account()
        _ = try await (first, second)
        let refreshes = StubURLProtocol.requests.filter { $0.route == "POST auth/refresh" }
        #expect(refreshes.map(\.body) == [#"{"refresh_token":"old-refresh"}"#])
        #expect(refreshes.first?.token == nil)
        #expect(StubURLProtocol.requests.filter { $0.route == "GET auth/me" }.map(\.token) == .init(repeating: "Bearer new-access", count: 2))
        #expect(await api.credentials.session?.refreshToken == "new-refresh")
        #expect(await api.credentials.session?.account == account)
    }

    @Test func retriesOnceWhenTheServerRefusesTheToken() async throws {
        let api = client([
            .init(route: "GET auth/me", status: 401, body: #"{"error": "expired"}"#),
            .init(route: "GET auth/me", status: 200, body: me),
            .init(route: "POST auth/refresh", status: 200, body: renewed),
        ], signedInFor: 600)
        #expect(try await api.account().username == "viewer")
        #expect(StubURLProtocol.requests.map(\.route) == ["GET auth/me", "POST auth/refresh", "GET auth/me"])
    }

    @Test func endsTheSessionWhenTheServerSaysSo() async throws {
        let api = client([.init(status: 401, body: #"{"error": "revoked"}"#)], signedInFor: 5)
        let session = Session(api: api)
        #expect(session.isSignedIn)
        let watching = Task { await session.watch() }
        await #expect(throws: APIError.signedOut) { try await api.account() }
        while session.isSignedIn { try await Task.sleep(for: .milliseconds(10)) }
        #expect(session.notice?.isProblem == true)
        #expect(session.generation == 1)
        #expect(await api.credentials.session == nil)
        watching.cancel()
    }

    @Test func staysSignedInWhenTheRefreshFailsForAnotherReason() async throws {
        let api = client([
            .init(route: "POST auth/refresh", status: 503, body: "{}"), .init(status: 200, body: me),
        ], signedInFor: 5)
        _ = try await api.account()
        #expect(await api.credentials.session?.refreshToken == "old-refresh")
        #expect(StubURLProtocol.requests.last?.token == "Bearer old-access")
    }

    @Test func reportsThatARequestNeedsAnAccount() async {
        let api = client([.init(status: 401, body: #"{"error": "Unauthorized"}"#)])
        await #expect(throws: APIError.signedOut) { try await api.account() }
    }

    @Test func continuesAfterSigningIn() async throws {
        let api = client([.init(status: 200, body: me)])
        let session = Session(api: api)
        var done = 0
        session.perform("save this clip", failure: "Couldn't save the clip.") { done += 1 }
        #expect(session.prompt?.purpose == "save this clip")
        #expect(done == 0)
        try await session.signIn(with: TokenResponse(accessToken: "a", refreshToken: "r", expiresIn: 900))
        #expect(done == 1)
        #expect(session.prompt == nil)
        #expect(session.account?.username == "viewer")
    }

    @Test func forgetsTokensWhenTheAccountCannotBeRead() async {
        let api = client([.init(status: 500, body: "{}")])
        let session = Session(api: api)
        await #expect(throws: APIError.self) {
            try await session.signIn(with: TokenResponse(accessToken: "a", refreshToken: "r", expiresIn: 900))
        }
        #expect(!session.isSignedIn)
        #expect(await api.credentials.session == nil)
    }

    @Test func signsOutHereAndOnTheServer() async {
        let api = client([.init(status: 200, body: "{}")], signedInFor: 600)
        let session = Session(api: api)
        CommentsModel(clipID: UUID(), api: api).keep("Not sent", replyingTo: nil)
        await session.signOut()
        #expect(!session.isSignedIn)
        #expect(UserDefaults.standard.object(forKey: CommentsModel.draftsKey) == nil)
        #expect(StubURLProtocol.requests.map(\.route) == ["POST auth/logout"])
        #expect(StubURLProtocol.requests.first?.body == #"{"refresh_token":"old-refresh"}"#)
    }

    @Test func readsBothSignInAnswers() throws {
        guard case .signedIn(let tokens) = try decode(SignInResult.self, "auth-session") else { Issue.record("no session"); return }
        #expect(tokens.refreshToken == "example-refresh")
        guard case .needsCode(let challenge) = try decode(SignInResult.self, "auth-mfa-required") else { Issue.record("no challenge"); return }
        #expect(challenge.mfaChallenge == "example-challenge")
    }

    @Test func buildsTheSignInAddress() throws {
        let attempt = TwitchSignIn()
        let url = attempt.url(for: URL(string: "https://clpr.tv/api/v1")!)
        let items = Dictionary(uniqueKeysWithValues: try #require(
            URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        ).map { ($0.name, $0.value) })
        #expect(url.path() == "/api/v1/auth/twitch")
        #expect(items["client"] == "ios" && items["code_challenge_method"] == "S256")
        #expect(items["state"] == attempt.state && items["code_challenge"] == attempt.challenge)
        #expect(attempt.verifier.count == 43 && attempt.challenge.count == 43)
        #expect(!url.absoluteString.contains(attempt.verifier))
        #expect(TwitchSignIn().state != attempt.state)
    }

    @Test func checksWhereTheCodeCameFrom() throws {
        let attempt = TwitchSignIn()
        func code(_ text: String) throws -> String { try attempt.code(from: URL(string: text)!) }
        #expect(try code("https://clpr.tv/app/signed-in?code=abc&state=\(attempt.state)") == "abc")
        #expect(throws: SignInError.failed) { try code("https://clpr.tv/app/signed-in?code=abc&state=other") }
        #expect(throws: SignInError.failed) { try code("https://clpr.test/app/signed-in?code=abc&state=\(attempt.state)") }
        #expect(throws: SignInError.failed) { try code("https://clpr.tv/app/signed-in?state=\(attempt.state)") }
        #expect(throws: SignInError.denied) { try code("https://clpr.tv/app/signed-in?error=access_denied&state=\(attempt.state)") }
    }

    private func client(_ responses: [StubURLProtocol.Response], signedInFor seconds: TimeInterval? = nil) -> APIClient {
        let configuration = URLSessionConfiguration.ephemeral
        StubURLProtocol.install(responses, in: configuration)
        let saved = seconds.map {
            SavedSession(accessToken: "old-access", refreshToken: "old-refresh", expiresAt: .now + $0, account: account)
        }
        return APIClient(
            baseURL: URL(string: "https://clpr.test/api/v1")!, session: URLSession(configuration: configuration),
            store: MemoryStore(saved)
        )
    }

    private func decode<Value: Decodable>(_: Value.Type, _ name: String) throws -> Value {
        try JSONDecoder.clpr.decode(Value.self, from: Data(fixture(name).utf8))
    }
} }
