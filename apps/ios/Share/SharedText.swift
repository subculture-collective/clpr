import Foundation

/// The private address that carries text from the share sheet to the app.
enum SharedText {
    static func address(for text: String) -> URL? {
        var parts = URLComponents()
        parts.scheme = "tv.clpr.app"
        parts.host = "share"
        parts.queryItems = [URLQueryItem(name: "text", value: text)]
        return parts.url
    }

    /// Nil for any other address.
    static func read(_ url: URL) -> String? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == "tv.clpr.app", parts.host == "share" else { return nil }
        return parts.queryItems?.first { $0.name == "text" }?.value
    }
}
