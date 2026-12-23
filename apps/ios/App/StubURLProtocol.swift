#if DEBUG
import Foundation
import Synchronization

/// Lets tests supply API responses. UI tests set `CLPR_STUB_RESPONSES` to a JSON array of
/// `{"status": 200, "body": "...", "route": "POST clips/1/vote"}`. A response with a route answers
/// only that method and path; the others answer whatever is left. Both kinds are used in order, and
/// the last one that fits repeats. Every row of a list asks for its clip's tags, so without a route
/// of its own that request gets none and isn't recorded. Status 0 means no connection. Compiled out of release builds.
final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    struct Response: Codable, Sendable {
        var route: String?
        let status: Int
        let body: String
    }

    struct Request: Sendable {
        let route: String
        let url: URL
        let token: String?
        let body: String
    }

    private static let responses = Mutex<[Response]>([])
    private static let received = Mutex<[Request]>([])
    static var requests: [Request] { received.withLock { $0 } }
    static var lastURL: URL? { requests.last?.url }

    static var isRequested: Bool { ProcessInfo.processInfo.environment["CLPR_STUB_RESPONSES"] != nil }

    /// Returns where to keep the session, or nil when the test asked for no stubs.
    /// `CLPR_STUB_ACCOUNT` holds the account to start signed in as.
    static func installIfRequested(in configuration: URLSessionConfiguration) -> (any SessionStore)? {
        let environment = ProcessInfo.processInfo.environment
        guard let text = environment["CLPR_STUB_RESPONSES"] else { return nil }
        install(try! JSONDecoder().decode([Response].self, from: Data(text.utf8)), in: configuration)
        // Each test starts with untouched settings, unless it relaunches to check what was kept.
        if environment["CLPR_STUB_KEEP_SETTINGS"] == nil, let app = Bundle.main.bundleIdentifier {
            UserDefaults.standard.removePersistentDomain(forName: app)
        }
        guard let account = environment["CLPR_STUB_ACCOUNT"] else { return MemoryStore() }
        return MemoryStore(SavedSession(
            accessToken: "access", refreshToken: "refresh", expiresAt: .distantFuture,
            account: try! JSONDecoder.clpr.decode(Account.self, from: Data(account.utf8))
        ))
    }

    static func install(_ list: [Response], in configuration: URLSessionConfiguration) {
        responses.withLock { $0 = list }
        received.withLock { $0 = [] }
        configuration.protocolClasses = [StubURLProtocol.self]
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        let path = url.path().split(separator: "/api/v1/", maxSplits: 1).last.map(String.init) ?? ""
        let route = "\(request.httpMethod ?? "GET") \(path)"
        if route.wholeMatch(of: /GET clips\/[^\/]+\/tags/) != nil,
           !Self.responses.withLock({ list in list.contains { $0.route == route } }) {
            answer(Response(status: 200, body: #"{"tags": []}"#), to: url)
            return
        }
        Self.received.withLock {
            $0.append(Request(
                route: route, url: url, token: request.value(forHTTPHeaderField: "Authorization"), body: sentBody()
            ))
        }
        let next = Self.responses.withLock { list -> Response in
            let wanted: String? = list.contains { $0.route == route } ? route : nil
            guard let index = list.firstIndex(where: { $0.route == wanted }) else {
                return Response(status: 404, body: #"{"error": "No stub for \#(route)"}"#)
            }
            return list.count { $0.route == wanted } > 1 ? list.remove(at: index) : list[index]
        }
        answer(next, to: url)
    }

    private func answer(_ next: Response, to url: URL) {
        guard next.status != 0,
              let response = HTTPURLResponse(url: url, statusCode: next.status, httpVersion: nil, headerFields: nil)
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(next.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    /// URLSession hands a protocol the body as a stream.
    private func sentBody() -> String {
        guard let stream = request.httpBodyStream else { return String(decoding: request.httpBody ?? Data(), as: UTF8.self) }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { data.append(contentsOf: buffer[..<count]) }
        return String(decoding: data, as: UTF8.self)
    }
}
#endif
