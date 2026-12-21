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

    /// Hot clips, or the clips in `collection`.
    func clips(in collection: ClipCollection.Source? = nil, page: Int) async throws -> ClipPage {
        var query = ["sort": "hot", "page": String(page), "limit": "25"]
        switch collection {
        case .topic(let slug):
            let found: TopicClips = try await get("categories/\(slug)/clips", query: query)
            return ClipPage(items: found.clips ?? [], next: found.hasMore ? page + 1 : nil)
        case .playlist(let id):
            let found: PlaylistClips = try await get(
                "playlists/\(id.uuidString.lowercased())", query: ["page": String(page), "limit": "25"]
            )
            return ClipPage(items: found.data.clips ?? [], next: found.meta.hasNext ? page + 1 : nil)
        case .creator(let id):
            query["broadcaster_id"] = id
            query["sort"] = "new"
        case .category(let id):
            query["twitch_category_id"] = id
        case nil:
            break
        }
        let found: ClipResponse = try await get("clips", query: query)
        return ClipPage(items: found.data, next: found.meta.hasNext ? page + 1 : nil)
    }

    func playlists(page: Int) async throws -> Page<Playlist, Int> {
        let found: PlaylistResponse = try await get("playlists/public", query: ["page": String(page), "limit": "25"])
        return Page(items: found.data, next: found.meta.hasNext ? page + 1 : nil)
    }

    func topics() async throws -> [Topic] {
        let found: TopicResponse = try await get("categories", query: ["type": "topic", "public": "true"])
        return found.categories ?? []
    }

    func topics(ofClip id: UUID) async throws -> [ClipTopic] {
        let found: ClipTopicResponse = try await get("clips/\(id.uuidString.lowercased())/topics")
        return found.topics
    }

    func categories(page: Int) async throws -> Page<Category, Int> {
        let found: CategoryResponse = try await get("games/trending", query: ["page": String(page), "limit": "50"])
        return Page(items: found.games ?? [], next: found.hasMore ? page + 1 : nil)
    }

    func creators() async throws -> [CreatorListing] {
        let found: CreatorResponse = try await get("broadcasters/discover", query: ["limit": "12"])
        return CreatorListing.Rail.allCases.flatMap { rail in
            found.data[rail].map { CreatorListing(rail: rail, creator: $0) }
        }
    }

    /// Editions from the days before `day`, or the latest ones. The cursor is a day, like "2026-11-16".
    func countdowns(before day: String?) async throws -> Page<CountdownEdition, String> {
        let found: CountdownResponse = try await get("countdowns", query: day.map { ["before": $0] } ?? [:])
        return Page(items: found.data, next: found.meta.nextBefore)
    }

    func countdown(_ edition: CountdownEdition) async throws -> CountdownEdition {
        let found: CountdownDetail = try await get("countdowns/\(edition.editionDate)/\(edition.seriesSlug)")
        return found.data
    }

    func search(_ search: ClipSearch, page: Int) async throws -> ClipPage {
        let found: ClipSearchResponse = try await get("search", query: [
            search.scope.rawValue: search.text, "type": "clips", "page": String(page), "limit": "20",
        ])
        return ClipPage(items: found.results.clips, next: page < found.meta.totalPages ? page + 1 : nil)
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
