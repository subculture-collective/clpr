import Foundation

enum APIError: Error, Equatable {
    case offline
    case rateLimited(retryAfter: Int?)
    case server(status: Int, message: String?)
    case invalidResponse
}

struct APIClient: Sendable {
    let baseURL: URL
    let session: URLSession

    static func live() -> APIClient {
        guard let text = Bundle.main.object(forInfoDictionaryKey: "CLPRAPIBaseURL") as? String,
              let url = URL(string: text) else {
            preconditionFailure("CLPRAPIBaseURL is missing from Info.plist")
        }
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 20
        configuration.httpCookieStorage = nil
        #if DEBUG
        StubURLProtocol.installIfRequested(in: configuration)
        #endif
        return APIClient(baseURL: url, session: URLSession(configuration: configuration))
    }

    func clips(page: Int) async throws -> ClipPage {
        try await get("clips", query: ["sort": "hot", "page": String(page), "limit": "25"])
    }

    func search(_ search: ClipSearch, page: Int) async throws -> ClipPage {
        let found: ClipSearchPage = try await get("search", query: [
            search.scope.rawValue: search.text, "type": "clips", "page": String(page), "limit": "20",
        ])
        return ClipPage(
            data: found.results.clips,
            meta: .init(page: found.meta.page, hasNext: found.meta.page < found.meta.totalPages)
        )
    }

    func clip(id: UUID) async throws -> Clip {
        let detail: ClipDetail = try await get("clips/\(id.uuidString.lowercased())")
        return detail.data
    }

    private func get<Response: Decodable>(_ path: String, query: [String: String] = [:]) async throws -> Response {
        let url = baseURL.appending(path: path).appending(queryItems: query.sorted { $0.key < $1.key }.map(URLQueryItem.init))
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(from: url)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch is URLError {
            throw APIError.offline
        }
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw APIError.invalidResponse }
        guard (200..<300).contains(status) else {
            let body = try? JSONDecoder.clpr.decode(ErrorBody.self, from: data)
            if status == 429 { throw APIError.rateLimited(retryAfter: body?.retryAfter) }
            throw APIError.server(status: status, message: body?.message)
        }
        do {
            return try JSONDecoder.clpr.decode(Response.self, from: data)
        } catch {
            throw APIError.invalidResponse
        }
    }
}

/// The API returns `{"error": "message"}` or `{"error": {"code": ..., "message": ...}}`.
struct ErrorBody: Decodable {
    let message: String
    let retryAfter: Int?

    private enum CodingKeys: String, CodingKey { case error, retryAfter }
    private struct Detail: Decodable { let message: String }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        retryAfter = try container.decodeIfPresent(Int.self, forKey: .retryAfter)
        if let text = try? container.decode(String.self, forKey: .error) {
            message = text
        } else {
            message = try container.decode(Detail.self, forKey: .error).message
        }
    }
}
