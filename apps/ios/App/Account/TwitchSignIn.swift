import CryptoKit
import Foundation

enum SignInError: Error, Equatable {
    /// They closed Twitch's page.
    case cancelled
    /// They told Twitch no.
    case denied
    case failed
}

/// One try at signing in with Twitch. docs/product/native-sign-in.md describes the steps.
struct TwitchSignIn: Sendable {
    static let callbackHost = "clpr.tv"
    static let callbackPath = "/app/signed-in"

    let state = Self.random()
    /// Proves to the API that this app started the sign-in. It never leaves in a URL.
    let verifier = Self.random()

    var challenge: String { Self.encode(Data(SHA256.hash(data: Data(verifier.utf8)))) }

    func url(for baseURL: URL) -> URL {
        baseURL.appending(path: "auth/twitch").appending(queryItems: [
            URLQueryItem(name: "client", value: "ios"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
        ])
    }

    static func isCallback(_ url: URL) -> Bool {
        url.scheme == "https" && url.host() == callbackHost && url.path() == callbackPath
    }

    /// The code to exchange for a session.
    func code(from callback: URL) throws(SignInError) -> String {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        guard Self.isCallback(callback), value("state") == state else { throw .failed }
        if let error = value("error") { throw error == "access_denied" ? .denied : .failed }
        guard let code = value("code"), !code.isEmpty else { throw .failed }
        return code
    }

    private static func random() -> String {
        // SystemRandomNumberGenerator is cryptographically secure on Apple platforms.
        encode(Data((0..<32).map { _ in UInt8.random(in: .min ... .max) }))
    }

    private static func encode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "")
    }
}
