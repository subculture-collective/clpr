#if DEBUG
import Foundation
import Synchronization

/// Lets UI tests supply API responses. Set `CLPR_STUB_RESPONSES` to a JSON array of
/// `{"status": 200, "body": "..."}`. Responses are used in order and the last one repeats.
/// Status 0 means no connection. Compiled out of release builds.
final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    struct Response: Codable, Sendable {
        let status: Int
        let body: String
    }

    private static let responses = Mutex<[Response]>([])
    private static let requested = Mutex<URL?>(nil)
    static var lastURL: URL? { requested.withLock { $0 } }

    static func installIfRequested(in configuration: URLSessionConfiguration) {
        guard let text = ProcessInfo.processInfo.environment["CLPR_STUB_RESPONSES"] else { return }
        install(try! JSONDecoder().decode([Response].self, from: Data(text.utf8)), in: configuration)
    }

    static func install(_ list: [Response], in configuration: URLSessionConfiguration) {
        responses.withLock { $0 = list }
        configuration.protocolClasses = [StubURLProtocol.self]
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.requested.withLock { $0 = request.url }
        let next = Self.responses.withLock { $0.count > 1 ? $0.removeFirst() : $0[0] }
        guard next.status != 0,
              let response = HTTPURLResponse(url: request.url!, statusCode: next.status, httpVersion: nil, headerFields: nil)
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(next.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
#endif
