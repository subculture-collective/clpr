import SwiftUI
import WebKit

/// Twitch's own clip player in a web view. Twitch requires at least 400 by 300 points,
/// an HTTPS parent domain, and nothing drawn over the player.
struct TwitchPlayer: UIViewRepresentable {
    nonisolated static let page = URL(string: "https://clpr.tv/")!

    let clipID: String
    let onFailure: () -> Void
    let openURL: (URL) -> Void

    /// The largest player that fits the width and height, or nil when Twitch's minimum doesn't.
    nonisolated static func size(fitting area: CGSize) -> CGSize? {
        guard area.width >= 400, area.height >= 300 else { return nil }
        return CGSize(width: area.width, height: min(area.height, max(300, area.width * 9 / 16)))
    }

    nonisolated static func html(clipID: String) -> String {
        var embed = URLComponents(string: "https://clips.twitch.tv/embed")!
        embed.queryItems = [
            URLQueryItem(name: "clip", value: clipID),
            URLQueryItem(name: "parent", value: page.host()),
            URLQueryItem(name: "autoplay", value: "true"),
            URLQueryItem(name: "muted", value: "false"),
        ]
        let source = embed.string!
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
        return """
        <!doctype html>
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>html, body { margin: 0; height: 100%; background: #000 } \
        iframe { display: block; width: 100%; height: 100%; border: 0 }</style>
        <iframe src="\(source)" title="Twitch clip player" allow="autoplay; fullscreen" allowfullscreen></iframe>
        """
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        // The person already tapped Play on the poster.
        configuration.mediaTypesRequiringUserActionForPlayback = []
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        view.scrollView.isScrollEnabled = false
        view.isOpaque = false
        view.backgroundColor = .black
        view.accessibilityIdentifier = "Twitch player"
        context.coordinator.load(in: view)
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.timeout?.cancel()
        view.stopLoading()
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        fileprivate var timeout: Task<Void, Never>?
        private let player: TwitchPlayer

        init(_ player: TwitchPlayer) { self.player = player }

        func load(in view: WKWebView) {
            view.loadHTMLString(TwitchPlayer.html(clipID: player.clipID), baseURL: TwitchPlayer.page)
            // WebKit doesn't report a frame that fails to connect, so wait for its response instead.
            timeout?.cancel()
            timeout = Task { [player] in
                try? await Task.sleep(for: .seconds(15))
                if !Task.isCancelled { player.onFailure() }
            }
        }

        func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let frame = action.targetFrame, frame.isMainFrame, action.request.url != TwitchPlayer.page else { return .allow }
            open(action.request.url)
            return .cancel
        }

        func webView(_ view: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
            if !response.isForMainFrame, let http = response.response as? HTTPURLResponse {
                timeout?.cancel()
                if http.statusCode >= 400 { player.onFailure() }
            }
            return .allow
        }

        /// Links that ask for a new window leave the app.
        func webView(
            _ view: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
            for action: WKNavigationAction, windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            open(action.request.url)
            return nil
        }

        func webViewWebContentProcessDidTerminate(_ view: WKWebView) { load(in: view) }

        private func open(_ url: URL?) {
            guard let url, url.scheme == "https" else { return }
            player.openURL(url)
        }
    }
}
