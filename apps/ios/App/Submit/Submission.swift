import Foundation

/// A clip someone sent to clpr, and what became of it.
struct Submission: Decodable, Identifiable, Sendable, Hashable {
    let id: UUID
    /// Set once the clip is published.
    let clipId: UUID?
    let title: String?
    let customTitle: String?
    /// "pending", "approved" or "rejected".
    let status: String
    let rejectionReason: String?
    let broadcasterName: String?
    let gameName: String?
    let thumbnailUrl: String?
    let tags: [String]?
    let createdAt: Date
    let reviewedAt: Date?

    var name: String { customTitle ?? title ?? "Untitled clip" }

    var statusText: String {
        switch status {
        case "approved": "Approved"
        case "rejected": "Not approved"
        default: "Waiting for review"
        }
    }
}

struct SubmissionStats: Decodable, Sendable, Hashable {
    let totalSubmissions: Int
    let approvedCount: Int
    let rejectedCount: Int
    let pendingCount: Int
    /// A percentage.
    let approvalRate: Double
}

/// What Twitch says about a clip, before it is submitted.
struct ClipPreview: Decodable, Equatable, Sendable {
    let title: String
    let streamerName: String
    let gameName: String?
    let viewCount: Int
    let duration: Double
    /// Empty when Twitch has none.
    let thumbnailUrl: String
}

struct ClipStatus: Decodable, Sendable {
    struct Found: Decodable, Sendable { let id: UUID }

    let exists: Bool
    let canBeClaimed: Bool
    let clip: Found?
}

/// A submission as it is being written. It stays on the device until it is sent.
struct SubmissionDraft: Codable, Equatable, Sendable {
    var link = ""
    var title = ""
    var tags: [String] = []
    var isMature = false
    var reason = ""
    /// The title and tag filled in from Twitch for `suggestedFor`, which another clip may replace.
    var suggestedTitle: String?
    var suggestedTag: String?
    var suggestedFor: String?

    var isEmpty: Bool { self == SubmissionDraft() }

    /// Whether someone typed more here than the link.
    var saysMore: Bool {
        var rest = self
        rest.dropSuggestions(unlessFor: nil)
        rest.link = ""
        return !rest.isEmpty
    }

    /// Titles are optional, but the server refuses very short ones.
    var titleIsTooShort: Bool {
        let length = title.trimmingCharacters(in: .whitespaces).utf8.count
        return length > 0 && length < 3
    }

    mutating func fill(from preview: ClipPreview, link: String) {
        dropSuggestions(unlessFor: link)
        suggestedFor = link
        if title.isEmpty {
            title = preview.title
            suggestedTitle = preview.title
        }
        if tags.isEmpty, let tag = preview.gameName.flatMap(Self.tag) {
            tags = [tag]
            suggestedTag = tag
        }
    }

    /// Takes away what Twitch filled in for another clip, unless it has been edited since.
    mutating func dropSuggestions(unlessFor link: String?) {
        guard suggestedFor != nil, suggestedFor != link else { return }
        if title == suggestedTitle { title = "" }
        if tags == suggestedTag.map({ [$0] }) { tags = [] }
        suggestedTitle = nil
        suggestedTag = nil
        suggestedFor = nil
    }

    /// The server takes lowercase letters, numbers and hyphens, 2 to 50 of them.
    static func tag(_ text: String) -> String? {
        let words = text.lowercased()
            .filter { ($0.isASCII && ($0.isLetter || $0.isNumber)) || $0 == "-" || $0.isWhitespace }
            .split { $0.isWhitespace || $0 == "-" }
        let slug = String(words.joined(separator: "-").prefix(50))
        return slug.count < 2 ? nil : slug
    }

    mutating func add(tag text: String) {
        guard let slug = Self.tag(text), !tags.contains(slug), tags.count < 10 else { return }
        tags.append(slug)
    }

    static let key = "submissionDraft"

    static func saved(in defaults: UserDefaults = .standard) -> SubmissionDraft {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? SubmissionDraft()
    }

    func save(in defaults: UserDefaults = .standard) {
        if isEmpty {
            defaults.removeObject(forKey: Self.key)
        } else {
            defaults.set(try? JSONEncoder().encode(self), forKey: Self.key)
        }
    }
}

/// What the address field holds.
enum ClipAddress: Equatable {
    case twitch(slug: String)
    /// Kick, TikTok or YouTube. The server works out which clip it is.
    case external(String)
    case unsupported

    /// Nil while the field is empty.
    init?(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let full = text.contains("://") ? text : "https://\(text)"
        guard let url = URL(string: full), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host()?.lowercased() else {
            self = .unsupported
            return
        }
        let path = url.pathComponents.filter { $0 != "/" }
        let slug: String? = switch host {
        case "clips.twitch.tv": path.count == 1 && path[0] != "embed" ? path[0] : nil
        case "twitch.tv", "www.twitch.tv", "m.twitch.tv":
            path.count >= 2 && path[path.count - 2] == "clip" ? path.last : nil
        default: nil
        }
        if let slug, slug.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) {
            self = .twitch(slug: slug)
        } else if ["kick.com", "tiktok.com", "youtube.com", "youtu.be"].contains(where: { host == $0 || host.hasSuffix(".\($0)") }),
                  !path.isEmpty {
            self = .external(full)
        } else {
            self = .unsupported
        }
    }

    /// The address to send.
    var link: String? {
        switch self {
        case .twitch(let slug): "https://clips.twitch.tv/\(slug)"
        case .external(let link): link
        case .unsupported: nil
        }
    }

    static let advice = "That isn't a clip link clpr can take. Use a Twitch, Kick, TikTok or YouTube clip link."
}

extension APIError {
    /// Why a clip or video wasn't submitted, and what to do about it.
    func submissionProblem(for address: ClipAddress?) -> String {
        switch self {
        case .offline:
            return "You're offline. Check your connection and try again."
        case .signedOut:
            return "Sign in and try again."
        // The submission limit answers with the time it lifts, other limits with seconds.
        case .rateLimited(let time?) where time > 1_000_000_000:
            let date = Date(timeIntervalSince1970: TimeInterval(time))
            return "You've reached the limit of 10 submissions an hour and 20 a day. Try again after \(date.formatted(date: .omitted, time: .shortened))."
        case .rateLimited:
            return "Too many tries. Wait a while and try again."
        case .server(status: 413, _, _):
            return "That video is too large. Choose a smaller one."
        case .server(status: 503, let message?, _) where message.contains("not configured"):
            return "Video uploads aren't available right now. Submit a clip link instead."
        case .server(status: 503, _, _):
            return "Submissions are temporarily unavailable. Try again shortly."
        case .server(status: 400..<500, let message?, _):
            if message == "unsupported source/platform" { return ClipAddress.advice }
            return message.last?.isPunctuation == true ? message : "\(message)."
        // The server fails this way when the clip was submitted before.
        case .server(status: 500, _, _) where address != nil:
            return "Couldn't submit the clip. It may already be waiting for review. Check My submissions, or try again later."
        case .server, .invalidResponse:
            return "Couldn't submit. Try again in a moment."
        }
    }
}

struct SubmissionPage: Decodable {
    struct Meta: Decodable {
        let page: Int
        let totalPages: Int
    }

    let data: [Submission]?
    let meta: Meta
}

/// A row of My submissions: the totals come before the first page of clips.
enum SubmissionEntry: Identifiable, Sendable {
    case stats(SubmissionStats)
    case submission(Submission)

    var id: String {
        switch self {
        case .stats: "stats"
        case .submission(let submission): submission.id.path
        }
    }
}

extension APIClient {
    func status(ofTwitchClip slug: String) async throws -> ClipStatus {
        try await get("submissions/check/\(slug)")
    }

    func preview(of link: String) async throws -> ClipPreview {
        let found: Envelope<ClipPreview> = try await get("submissions/metadata", query: ["url": link])
        return found.data
    }

    func submit(_ draft: SubmissionDraft, link: String) async throws -> Submission {
        struct Body: Encodable {
            let clipUrl: String
            let customTitle: String?
            let tags: [String]
            let isNsfw: Bool
            let submissionReason: String?
        }
        struct Answer: Decodable { let submission: Submission }
        let answer: Answer = try await send(.post, "submissions", body: Body(
            clipUrl: link, customTitle: draft.title.nonBlank, tags: draft.tags, isNsfw: draft.isMature,
            submissionReason: draft.reason.nonBlank
        ))
        return answer.submission
    }

    /// The last few sent, newest first.
    func recentSubmissions() async throws -> [Submission] {
        let found: SubmissionPage = try await get("submissions", query: ["page": "1", "limit": "5"])
        return found.data ?? []
    }

    func submissions(page: Int) async throws -> Page<SubmissionEntry, Int> {
        let found: SubmissionPage = try await get("submissions", query: ["page": String(page), "limit": "20"])
        var entries = (found.data ?? []).map(SubmissionEntry.submission)
        if page == 1, !entries.isEmpty {
            // The totals are extra; the list is complete without them.
            let stats: Envelope<SubmissionStats>? = try? await get("submissions/stats")
            if let stats { entries.insert(.stats(stats.data), at: 0) }
        }
        return Page(items: entries, next: found.meta.page < found.meta.totalPages ? page + 1 : nil)
    }
}

extension String {
    /// The address in text that may say more than the address, or all of it if it has none.
    var firstLink: String {
        split(whereSeparator: \.isWhitespace).first { $0.contains("://") }.map(String.init)
            ?? trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Nil instead of a string with nothing to read in it.
    var nonBlank: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
