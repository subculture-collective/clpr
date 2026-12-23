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
        let ranked = entries.filter { $0.score > 0 }.map {
            Ranked(rank: $0.rank, name: $0.displayName, detail: $0.score.counted(unit), username: $0.username)
        }
        // Entries come in order of score, so one without points means the rest have none.
        return Page(items: ranked, next: entries.count == 50 && ranked.count == entries.count ? page + 1 : nil)
    }
}

struct LeaderboardsView: View {
    let api: APIClient
    @State private var board = Board.karma
    @Environment(\.openURL) private var openURL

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
        let link = LinkRow(title: entry.name, detail: entry.detail, rank: entry.rank)
        if let id = entry.broadcasterID {
            NavigationLink(value: ClipCollection(title: entry.name, source: .creator(id: id))) { link }
        } else if let username = entry.username {
            Button { openURL(SearchPerson.profileURL(username)) } label: { link }
        }
    }
}
