import Foundation

enum APIError: Error, Equatable {
    case offline
    /// The request needs an account, or the session ended.
    case signedOut
    case rateLimited(retryAfter: Int?)
    /// `code` is the API's own name for the problem, like "MFA_CHALLENGE_EXPIRED".
    case server(status: Int, message: String?, code: String? = nil)
    case invalidResponse
}

enum HTTPMethod: String {
    case get = "GET", post = "POST", put = "PUT", patch = "PATCH", delete = "DELETE"
}

/// Requests for each feature live in extensions beside its screens.
struct APIClient: Sendable {
    let baseURL: URL
    let session: URLSession
    let credentials: Credentials

    init(baseURL: URL, session: URLSession, store: any SessionStore = MemoryStore()) {
        self.baseURL = baseURL
        self.session = session
        credentials = Credentials(store: store)
    }

    static func live() -> APIClient {
        guard let text = Bundle.main.object(forInfoDictionaryKey: "CLPRAPIBaseURL") as? String,
              let url = URL(string: text) else {
            preconditionFailure("CLPRAPIBaseURL is missing from Info.plist")
        }
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 20
        configuration.httpCookieStorage = nil
        // Responses can hold someone's private lists, so none are written to disk.
        configuration.urlCache = nil
        #if DEBUG
        if let stubbed = StubURLProtocol.installIfRequested(in: configuration) {
            return APIClient(baseURL: url, session: URLSession(configuration: configuration), store: stubbed)
        }
        #endif
        return APIClient(baseURL: url, session: URLSession(configuration: configuration), store: KeychainStore())
    }

    /// Hot clips, or the clips in `collection`.
    func clips(in collection: ClipCollection.Source? = nil, page: Int) async throws -> ClipPage {
        var query = ["sort": "hot", "page": String(page), "limit": "25"]
        switch collection {
        case .topic(let slug):
            return try await clips(inTopic: slug, sort: .hot, timeframe: .all, page: page)
        case .playlist(let id):
            let found: PlaylistClips = try await get(
                "playlists/\(id.path)", query: ["page": String(page), "limit": "25"]
            )
            return ClipPage(items: found.data.clips ?? [], next: found.meta.hasNext ? page + 1 : nil)
        case .clippedBy(let id):
            let found: ClipResponse = try await get("creators/\(id)/clips", query: ["page": String(page), "limit": "25"])
            return ClipPage(items: found.data, next: found.meta.hasNext ? page + 1 : nil)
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
        let found: ClipTopicResponse = try await get("clips/\(id.path)/topics")
        return found.topics
    }

    func categories(page: Int) async throws -> Page<Category, Int> {
        let found: CategoryResponse = try await get("games/trending", query: ["page": String(page), "limit": "50"])
        return Page(items: found.games ?? [], next: found.hasMore ? page + 1 : nil)
    }

    /// Public playlists, with the playlist of the day and the featured ones above the first page.
    func playlistListings(page: Int) async throws -> Page<PlaylistListing, Int> {
        // Those two are left out when they can't be read, and some days there is no playlist of the day.
        async let today: Envelope<Playlist>? = page == 1 ? try? await get("playlists/today") : nil
        async let featured: ListEnvelope<Playlist>? =
            page == 1 ? try? await get("playlists/featured", query: ["limit": "10"]) : nil
        let extras = await [today.map { PlaylistListing(heading: "Playlist of the day", playlist: $0.data) }]
            .compactMap(\.self)
            + (featured?.data ?? []).map { PlaylistListing(heading: "Featured", playlist: $0) }
        let found = try await playlists(page: page)
        var seen = Set<UUID>()
        let listings = extras + found.items.map { PlaylistListing(heading: "Public playlists", playlist: $0) }
        return Page(items: listings.filter { seen.insert($0.id).inserted }, next: found.next)
    }

    func creators() async throws -> [CreatorListing] {
        // Who is live is left out when it can't be read.
        async let live: ListEnvelope<LiveCreator>? = try? await get("broadcasters/live", query: ["limit": "12"])
        let found: CreatorResponse = try await get("broadcasters/discover", query: ["limit": "12"])
        func listed(_ rail: CreatorListing.Rail) -> [CreatorListing] {
            found.data[rail].map { CreatorListing(heading: rail.rawValue, creator: $0) }
        }
        let onAir = (await live?.data ?? []).map(\.listing)
        return listed(.trending) + listed(.rising) + onAir + listed(.new)
    }

    /// Editions from the days before `day`, or the latest ones. The cursor is a day, like "2026-11-16".
    func countdowns(before day: String?) async throws -> Page<CountdownEdition, String> {
        let found: CountdownResponse = try await get("countdowns", query: day.map { ["before": $0] } ?? [:])
        return Page(items: found.data, next: found.meta.nextBefore)
    }

    func countdown(day: String, series: String) async throws -> CountdownEdition {
        let found: CountdownDetail = try await get("countdowns/\(day)/\(series)")
        return found.data
    }

    /// `query` names a clip_id or a broadcaster_id.
    func countdownFeatures(_ query: [String: String]) async throws -> [CountdownFeature] {
        let found: ListEnvelope<CountdownFeature> = try await get("countdowns/featured", query: query)
        return found.data ?? []
    }

    /// The countdown's clips in the order they're counted down. A countdown names them without
    /// enough to play one, so each is asked for. Removed ones are left out.
    func countdownClips(_ edition: CountdownEdition) async throws -> [Clip] {
        let ranked = try await countdown(day: edition.editionDate, series: edition.seriesSlug).clips.sorted { $0.position > $1.position }
        return try await withThrowingTaskGroup(of: (Int, Clip?).self) { group in
            for (place, entry) in ranked.enumerated() {
                group.addTask {
                    do {
                        return (place, try await clip(id: entry.clipId))
                    } catch let error as APIError where error.isMissing {
                        return (place, nil)
                    }
                }
            }
            var found: [(Int, Clip?)] = []
            for try await result in group { found.append(result) }
            return found.sorted { $0.0 < $1.0 }.compactMap(\.1)
        }
    }

    func clip(id: UUID) async throws -> Clip {
        let detail: ClipDetail = try await get("clips/\(id.path)")
        return detail.data
    }

    // MARK: Sending requests

    func get<Response: Decodable>(_ path: String, query: [String: String] = [:]) async throws -> Response {
        try decode(await data(.get, path, query: query, body: nil))
    }

    /// Sends `body` as JSON with snake_case keys and reads the answer.
    func send<Response: Decodable>(
        _ method: HTTPMethod, _ path: String, query: [String: String] = [:], body: (any Encodable & Sendable)? = nil
    ) async throws -> Response {
        try decode(await data(method, path, query: query, body: body))
    }

    /// Sends a request whose answer doesn't matter beyond having worked.
    func send(
        _ method: HTTPMethod, _ path: String, query: [String: String] = [:], body: (any Encodable & Sendable)? = nil
    ) async throws {
        _ = try await data(method, path, query: query, body: body)
    }

    /// Sends a request without the account, for the steps of signing in and out.
    func sendAnonymously<Response: Decodable>(_ path: String, body: any Encodable & Sendable) async throws -> Response {
        try decode(await load(request(.post, path, query: [:], body: body)))
    }

    func data(
        _ method: HTTPMethod, _ path: String, query: [String: String] = [:], body: (any Encodable & Sendable)? = nil
    ) async throws -> Data {
        let request = try request(method, path, query: query, body: body)
        return try await authorized { try await load(request, token: $0) }
    }

    /// Runs `load` with the access token, and once more with a new one if the server refuses it.
    func authorized(_ load: @Sendable (String?) async throws -> Data) async throws -> Data {
        guard let token = try await credentials.accessToken(refresh: refresh) else {
            do {
                return try await load(nil)
            } catch APIError.server(status: 401, _, _) {
                throw APIError.signedOut
            }
        }
        do {
            return try await load(token)
        } catch APIError.server(status: 401, _, _) {
            let fresh = try await credentials.renew(replacing: token, refresh: refresh)
            return try await load(fresh)
        }
    }

    /// A WebSocket to `path`, signed in like any request. The server refuses one without an Origin.
    func webSocket(_ path: String) async throws -> URLSessionWebSocketTask {
        #if DEBUG
        // A stub can't answer one, so none is opened past it to the real server.
        if session.configuration.protocolClasses?.first == StubURLProtocol.self { throw APIError.offline }
        #endif
        guard var url = URLComponents(url: baseURL.appending(path: path), resolvingAgainstBaseURL: false),
              let scheme = url.scheme, let host = url.host else { throw APIError.invalidResponse }
        let origin = "\(scheme)://\(host)" + (url.port.map { ":\($0)" } ?? "")
        url.scheme = scheme == "https" ? "wss" : "ws"
        var request = URLRequest(url: url.url ?? baseURL)
        request.setValue(origin, forHTTPHeaderField: "Origin")
        if let token = try await credentials.accessToken(refresh: refresh) {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        return session.webSocketTask(with: request)
    }

    private func refresh(_ token: String) async throws -> TokenResponse {
        try await sendAnonymously("auth/refresh", body: ["refresh_token": token])
    }

    private func request(
        _ method: HTTPMethod, _ path: String, query: [String: String], body: (any Encodable & Sendable)?
    ) throws -> URLRequest {
        let items = query.sorted { $0.key < $1.key }.map(URLQueryItem.init)
        var request = URLRequest(url: baseURL.appending(path: path).appending(queryItems: items))
        request.httpMethod = method.rawValue
        if let body {
            request.httpBody = try JSONEncoder.clpr.encode(body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    private func load(_ request: URLRequest, token: String? = nil) async throws -> Data {
        var request = request
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch is URLError {
            throw APIError.offline
        }
        return try Self.checked(data, response)
    }

    /// The body of an answer that says the request worked.
    static func checked(_ data: Data, _ response: URLResponse) throws -> Data {
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw APIError.invalidResponse }
        guard (200..<300).contains(status) else {
            let body = try? JSONDecoder.clpr.decode(ErrorBody.self, from: data)
            if status == 429 { throw APIError.rateLimited(retryAfter: body?.retryAfter) }
            throw APIError.server(status: status, message: body?.message, code: body?.code)
        }
        return data
    }

    private func decode<Response: Decodable>(_ data: Data) throws -> Response {
        do {
            return try JSONDecoder.clpr.decode(Response.self, from: data)
        } catch {
            throw APIError.invalidResponse
        }
    }
}

/// Most answers wrap what was asked for in `data`.
struct Envelope<Value: Decodable>: Decodable { let data: Value }

/// One page of a list. The API sends null for some empty lists.
struct ListEnvelope<Item: Decodable & Sendable>: Decodable {
    /// Not every list says whether there is more: the rankings give only a total.
    struct Meta: Decodable { let hasNext: Bool? }

    let data: [Item]?
    let meta: Meta?

    func page(_ number: Int) -> Page<Item, Int> {
        Page(items: data ?? [], next: meta?.hasNext == true ? number + 1 : nil)
    }
}

extension JSONEncoder {
    static var clpr: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}

extension UUID {
    /// The API writes identifiers in lowercase.
    var path: String { uuidString.lowercased() }
}

/// The API returns `{"error": "message", "code": ...}` or `{"error": {"code": ..., "message": ...}}`.
struct ErrorBody: Decodable {
    let message: String
    let code: String?
    let retryAfter: Int?

    private enum CodingKeys: String, CodingKey { case error, code, retryAfter }
    private struct Detail: Decodable {
        let message: String
        let code: String?
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        retryAfter = try container.decodeIfPresent(Int.self, forKey: .retryAfter)
        if let text = try? container.decode(String.self, forKey: .error) {
            message = text
            code = try? container.decodeIfPresent(String.self, forKey: .code)
        } else {
            let detail = try container.decode(Detail.self, forKey: .error)
            message = detail.message
            code = detail.code
        }
    }
}
