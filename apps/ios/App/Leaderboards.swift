import SwiftUI

/// The website's three rankings.
enum Board: String, CaseIterable, Sendable {
    case karma = "Uppies"
    case engagement = "Engagement"
    case creators = "Creators"

    var emptyAdvice: String {
        switch self {
        case .karma: "Uppies rankings fill in as people vote on clips and comments."
        case .engagement: "Engagement rankings fill in as people vote, comment and submit clips."
        case .creators: "Creator rankings fill in as their clips get votes and comments on clpr."
        }
    }
}

/// One place in a ranking: a person with a `username`, or a creator with a `broadcasterID`.
struct Ranked: Identifiable, Sendable {
    let rank: Int
    let name: String
    let detail: String
    /// What someone did to earn their place, under the rest.
    var activity: String?
    var userID: UUID?
    var avatarURL: URL?
    var username: String?
    var broadcasterID: String?

    var id: String { "\(rank) \(name)" }
}

extension APIClient {
    /// The API lists everyone, so only those with points are ranked.
    func ranking(_ board: Board, page: Int) async throws -> Page<Ranked, Int> {
        struct Leaderboard: Decodable {
            struct Entry: Decodable {
                let rank: Int
                let username: String
                let displayName: String
                let score: Int
                let userId: UUID?
                let avatarUrl: String?
                let userRank: String?
                let totalComments: Int?
                let totalVotesCast: Int?
                let totalClipsSubmitted: Int?
            }

            let entries: [Entry]?
        }
        struct Broadcaster: Decodable {
            let broadcasterId: String
            let broadcasterName: String
            let totalClips: Int
            let totalComments: Int
            let followerCount: Int
            let engagementScore: Double
        }

        if board == .creators {
            let found: ListEnvelope<Broadcaster> = try await get("broadcasters/rankings", query: ["limit": "100"])
            let ranked = (found.data ?? []).filter { $0.engagementScore > 0 }.enumerated().map { index, it in
                let detail = [
                    "Engagement score \(it.engagementScore.formatted(.number.precision(.fractionLength(0...1))))",
                    it.totalClips.counted("clip"), it.totalComments.counted("comment"),
                    it.followerCount.counted("follower"),
                ].joined(separator: " · ")
                return Ranked(rank: index + 1, name: it.broadcasterName, detail: detail, broadcasterID: it.broadcasterId)
            }
            return Page(items: ranked, next: nil)
        }
        let path = board == .karma ? "leaderboards/karma" : "leaderboards/engagement"
        let found: Leaderboard = try await get(path, query: ["page": String(page), "limit": "50"])
        let entries = found.entries ?? []
        let unit = board == .karma ? "uppie" : "point"
        let ranked = entries.filter { $0.score > 0 }.map { (it: Leaderboard.Entry) -> Ranked in
            let done = [
                (it.totalComments, "comment"), (it.totalVotesCast, "vote"), (it.totalClipsSubmitted, "clip"),
            ].compactMap { count, noun in count.flatMap { $0 > 0 ? $0.counted(noun) : nil } }
            return Ranked(
                rank: it.rank, name: it.displayName,
                detail: [it.userRank?.nonEmpty, it.score.counted(unit)].compactMap(\.self).joined(separator: " · "),
                activity: done.isEmpty ? nil : done.joined(separator: " · "), userID: it.userId,
                avatarURL: it.avatarUrl.flatMap(URL.init(string:)), username: it.username
            )
        }
        // Entries come in order of score, so one without points means the rest have none.
        return Page(items: ranked, next: entries.count == 50 && ranked.count == entries.count ? page + 1 : nil)
    }
}

struct LeaderboardsView: View {
    let api: APIClient
    @Environment(Session.self) private var session
    @State private var board = Board.karma

    var body: some View {
        VStack(spacing: 0) {
            Picker("Ranking", selection: $board) {
                ForEach(Board.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            PagedList(
                ListCopy(items: "rankings", emptyTitle: "No rankings yet", emptyAdvice: board.emptyAdvice),
                fetch: { [api, board] in try await api.ranking(board, page: $0 ?? 1) }
            ) { _, entry in
                row(entry)
            }
            .id(board)
        }
        .background(Theme.background)
    }

    @ViewBuilder private func row(_ entry: Ranked) -> some View {
        let isYou = entry.userID != nil && entry.userID == session.account?.id
        let link = LinkRow(
            title: entry.name, detail: isYou ? "You · \(entry.detail)" : entry.detail, rank: entry.rank,
            portrait: entry.username == nil ? nil : .some(entry.avatarURL), note: entry.activity
        )
        .background(isYou ? Theme.surface : .clear)
        if let id = entry.broadcasterID {
            NavigationLink(value: ClipCollection(title: entry.name, source: .creator(id: id))) { link }
        } else if let username = entry.username {
            NavigationLink(value: UserRoute(username: username)) { link }
        }
    }
}
