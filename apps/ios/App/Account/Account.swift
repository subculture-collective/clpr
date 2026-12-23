import Foundation

/// The signed-in person's own account.
struct Account: Codable, Equatable, Sendable {
    let id: UUID
    let username: String
    var displayName: String
    var avatarUrl: URL?
    var bio: String?
    var karmaPoints: Int?
    /// "user", "moderator" or "admin".
    let role: String
    let accountType: String?
    var email: String?
    var twitchId: String?
}

/// Signing in either finishes or asks for a second step.
enum SignInResult: Decodable, Sendable {
    case signedIn(TokenResponse)
    case needsCode(MFAChallenge)

    private enum CodingKeys: String, CodingKey { case mfaRequired }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if try container.decodeIfPresent(Bool.self, forKey: .mfaRequired) == true {
            self = .needsCode(try MFAChallenge(from: decoder))
        } else {
            self = .signedIn(try TokenResponse(from: decoder))
        }
    }
}

struct MFAChallenge: Decodable, Equatable, Sendable {
    let mfaChallenge: String
}

extension APIClient {
    func account() async throws -> Account { try await get("auth/me") }

    func finishSignIn(_ attempt: TwitchSignIn, code: String) async throws -> SignInResult {
        try await sendAnonymously("auth/twitch/callback", body: [
            "code": code, "state": attempt.state, "code_verifier": attempt.verifier,
        ])
    }

    func verify(code: String, for challenge: MFAChallenge) async throws -> TokenResponse {
        try await sendAnonymously("auth/mfa/verify-login", body: [
            "code": code, "mfa_challenge": challenge.mfaChallenge,
        ])
    }

    /// Ends a session on the server. The app has already forgotten it.
    func signOut(refreshToken: String) async throws {
        struct Answer: Decodable {}
        let _: Answer = try await sendAnonymously("auth/logout", body: ["refresh_token": refreshToken])
    }

    #if DEBUG
    /// Only development servers have this.
    func signIn(asTestAccount username: String) async throws -> TokenResponse {
        try await sendAnonymously("auth/test-login", body: ["username": username])
    }
    #endif
}
