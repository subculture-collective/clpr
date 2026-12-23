import UIKit

/// "clpr" in another app's share sheet. It passes what was shared to the app, which opens a
/// page of clpr.tv or starts a submission; see AppLink. Nothing is sent from here.
final class ShareViewController: UIViewController {
    private var isStarted = false

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !isStarted else { return }
        isStarted = true
        Task {
            guard let text = await sharedText() else {
                return explain("There's no link to share", "Share a clip's link to submit it to clpr.")
            }
            guard let address = SharedText.address(for: text), await open(address) else {
                UIPasteboard.general.string = text
                return explain("Couldn't open clpr", "The link is copied. Open clpr, choose Submit a clip and paste it.")
            }
            extensionContext?.completeRequest(returningItems: nil)
        }
    }

    /// An app can share an address, or text with an address in it.
    private func sharedText() async -> String? {
        let items = extensionContext?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
        let providers = items.flatMap { $0.attachments ?? [] }
        for provider in providers {
            if let url: URL = await load(from: provider), !url.isFileURL { return url.absoluteString }
        }
        for provider in providers {
            if let text: String = await load(from: provider), text.contains("://") { return text }
        }
        return items.compactMap(\.attributedContentText?.string).first { $0.contains("://") }
    }

    private func load<T: _ObjectiveCBridgeable & Sendable>(from provider: NSItemProvider) async -> T?
    where T._ObjectiveCType: NSItemProviderReading {
        guard provider.canLoadObject(ofClass: T.self) else { return nil }
        return await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: T.self) { found, _ in continuation.resume(returning: found) }
        }
    }

    /// A share extension has no call of its own for opening its app, so this uses the one that
    /// the system puts at the end of the responder chain.
    private func open(_ url: URL) async -> Bool {
        var responder: UIResponder? = self
        while let current = responder {
            if let application = current as? UIApplication { return await application.open(url) }
            responder = current.next
        }
        return false
    }

    private func explain(_ title: String, _ message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { [weak self] _ in
            self?.extensionContext?.completeRequest(returningItems: nil)
        })
        present(alert, animated: true)
    }
}
