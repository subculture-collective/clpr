import Charts
import SwiftUI

struct PlatformAnalytics: Sendable {
    struct Overview: Decodable, Sendable {
        let totalUsers: Int
        let activeUsersDaily: Int?
        let activeUsersMonthly: Int?
        let totalClips: Int
        let clipsAddedToday: Int
        let totalVotes: Int
        let totalComments: Int
        /// Minutes.
        let avgSessionDuration: Double?
    }

    struct Content: Decodable, Sendable {
        struct Category: Decodable, Sendable {
            let gameName: String
            let clipCount: Int
        }

        struct Creator: Decodable, Sendable {
            let creatorName: String
            let viewCount: Int
        }

        struct Tag: Decodable, Sendable {
            let tagName: String
            let usageCount: Int
        }

        /// The API sends null for an empty list.
        let mostPopularGames: [Category]?
        let mostPopularCreators: [Creator]?
        let trendingTags: [Tag]?
    }

    struct Point: Decodable, Sendable {
        let date: Date
        let value: Int
    }

    let overview: Overview
    let content: Content
    let users: [Point]
    let clips: [Point]
}

extension APIClient {
    func platformAnalytics(days: Int) async throws -> PlatformAnalytics {
        struct Trend: Decodable { let data: [PlatformAnalytics.Point]? }
        func trend(_ metric: String) async throws -> [PlatformAnalytics.Point] {
            let found: Trend = try await get("admin/analytics/trends", query: ["metric": metric, "days": String(days)])
            return found.data ?? []
        }
        async let overview: PlatformAnalytics.Overview = get("admin/analytics/overview")
        async let content: PlatformAnalytics.Content = get("admin/analytics/content")
        async let users = trend("users")
        async let clips = trend("clips")
        return try await PlatformAnalytics(overview: overview, content: content, users: users, clips: clips)
    }
}

struct AnalyticsView: View {
    let api: APIClient
    @State private var days = 30

    var body: some View {
        Loaded("analytics", version: days, load: { [api, days] in try await api.platformAnalytics(days: days) }) { $found in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    overview(found.overview)
                    heading("Growth trends")
                    Picker("Range", selection: $days) {
                        ForEach([7, 30, 90, 365], id: \.self) { Text($0 == 365 ? "1 year" : "\($0) days") }
                    }
                    .pickerStyle(.segmented)
                    trend("New users over time", found.users)
                    trend("New clips over time", found.clips)
                    ranking(
                        "Most popular Twitch categories",
                        (found.content.mostPopularGames ?? []).map { ($0.gameName, $0.clipCount) }, unit: "clip"
                    )
                    ranking(
                        "Most popular creators",
                        (found.content.mostPopularCreators ?? []).map { ($0.creatorName, $0.viewCount) }, unit: "view"
                    )
                    ranking(
                        "Trending tags (last 7 days)",
                        (found.content.trendingTags ?? []).map { ($0.tagName, $0.usageCount) }, unit: "use"
                    )
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .navigationTitle("Platform analytics")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private func overview(_ found: PlatformAnalytics.Overview) -> some View {
        FactRow("Total users", found.totalUsers.formatted())
        FactRow("Daily active users", found.activeUsersDaily?.formatted() ?? "Unavailable")
        FactRow("Monthly active users", found.activeUsersMonthly?.formatted() ?? "Unavailable")
        FactRow("Total clips", found.totalClips.formatted())
        FactRow("Clips added today", found.clipsAddedToday.formatted())
        FactRow("Total votes", found.totalVotes.formatted())
        FactRow("Total comments", found.totalComments.formatted())
        FactRow(
            "Average session",
            found.avgSessionDuration.map { "\($0.formatted(.number.precision(.fractionLength(1)))) min" } ?? "Unavailable"
        )
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .font(Theme.title)
            .foregroundStyle(Theme.textPrimary)
            .padding(.top, 12)
            .accessibilityAddTraits(.isHeader)
    }

    /// The words under the title say what the chart shows, for anyone who can't see it.
    @ViewBuilder private func trend(_ title: String, _ points: [PlatformAnalytics.Point]) -> some View {
        heading(title)
        if let last = points.last, let most = points.max(by: { $0.value < $1.value }) {
            let total = points.reduce(0) { $0 + $1.value }
            Text("\(total.formatted()) in this range. Most on \(day(most.date)): \(most.value.formatted()). Latest, \(day(last.date)): \(last.value.formatted()).")
                .font(Theme.body)
                .foregroundStyle(Theme.textSecondary)
            Chart(points, id: \.date) {
                LineMark(x: .value("Day", $0.date), y: .value("New", $0.value))
                PointMark(x: .value("Day", $0.date), y: .value("New", $0.value))
            }
            .foregroundStyle(Theme.link)
            .frame(height: 180)
            .accessibilityHidden(true)
        } else {
            Text("Nothing in this range.").font(Theme.body).foregroundStyle(Theme.textSecondary)
        }
    }

    @ViewBuilder private func ranking(_ title: String, _ entries: [(name: String, count: Int)], unit: String) -> some View {
        heading(title)
        if entries.isEmpty {
            Text("Nothing yet.").font(Theme.body).foregroundStyle(Theme.textSecondary)
        }
        let most = max(entries.map(\.count).max() ?? 0, 1)
        ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
            VStack(alignment: .leading, spacing: 4) {
                FactRow(entry.name, entry.count.counted(unit))
                GeometryReader { space in
                    Theme.link.frame(width: space.size.width * Double(entry.count) / Double(most))
                }
                .frame(height: 4)
                .accessibilityHidden(true)
            }
        }
    }

    /// Trends count days in UTC.
    private func day(_ date: Date) -> String {
        var style = Date.FormatStyle(date: .abbreviated, time: .omitted)
        style.timeZone = .gmt
        return date.formatted(style)
    }
}
