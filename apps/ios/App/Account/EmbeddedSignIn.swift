#if DEBUG
import SwiftUI
import WebKit

/// Twitch's sign-in page inside the app, for development builds only. Released
/// builds use the system's browser, where the app can't see the page.
@MainActor
final class EmbeddedSignIn: NSObject, Identifiable, WKNavigationDelegate {
    let view: WKWebView
    private var continuation: CheckedContinuation<URL, any Error>?

    init(url: URL, continuation: CheckedContinuation<URL, any Error>) {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        view = WKWebView(frame: .zero, configuration: configuration)
        self.continuation = continuation
        super.init()
        view.navigationDelegate = self
        view.load(URLRequest(url: url))
    }

    func finish(_ result: Result<URL, any Error>) {
        continuation?.resume(with: result)
        continuation = nil
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url, TwitchSignIn.isCallback(url) else { return .allow }
        finish(.success(url))
        return .cancel
    }
}

struct EmbeddedSignInView: UIViewRepresentable {
    let signIn: EmbeddedSignIn

    func makeUIView(context: Context) -> WKWebView { signIn.view }
    func updateUIView(_ view: WKWebView, context: Context) {}
}
#endif
