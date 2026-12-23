import Charts
import SwiftUI

struct CreatorOverview: Decodable, Sendable {
    let totalClips: Int
    let totalViews: Int
    let totalUpvotes: Int
    let totalComments: Int
    /// A fraction: votes and comments for each view.
    let avgEngagementRate: Double
    let followerCount: Int
}

/// A clip among a creator's best, with what analytics counted for it.
struct RankedClip: Decodable, Identifiable, Sendable {
    let clip: Clip
    let views: Int
    let engagementRate: Double

    var id: UUID { clip.id }

    private enum CodingKeys: String, CodingKey { case views, engagementRate }

    init(from decoder: any Decoder) throws {
        clip = try Clip(from: decoder)
        let container = try decoder.container(keyedBy: CodingKeys.self)
        views = try container.decode(Int.self, forKey: .views)
        engagementRate = try container.decode(Double.self, forKey: .engagementRate)
    }

    var detail: String {
        [
            views.counted("view"), clip.voteScore.counted("vote"), (clip.commentCount ?? 0).counted("comment"),
            "\(engagementRate.percent) engagement",
        ].joined(separator: " · ")
    }
}

/// What one day brought, like views.
struct TrendPoint: Decodable, Identifiable, Sendable {
    let date: Date
    let value: Int

    var id: Date { date }

    var day: String { date.formatted(Date.FormatStyle(timeZone: .gmt).month(.abbreviated).day()) }
}

extension [TrendPoint] {
    /// What a chart of these says, in words.
    var summary: String {
        guard let best = self.max(by: { $0.value < $1.value }) else { return "" }
        let total = reduce(0) { $0 + $1.value }
        return "\(total.formatted()) in total. Most on \(best.day): \(best.value.formatted())."
    }
}

struct Audience: Decodable, Sendable {
    struct Country: Decodable, Sendable {
        let country: String
        let viewCount: Int
        /// Of 100.
        let percentage: Double

        var name: String {
            guard country != "XX" else { return "Unknown" }
            return Locale(identifier: "en_US").localizedString(forRegionCode: country) ?? country
        }
    }

    struct Device: Decodable, Sendable {
        let deviceType: String
        let viewCount: Int
        let percentage: Double
    }

    let topCountries: [Country]?
    let deviceTypes: [Device]?
    let totalViews: Int
}

struct CreatorReport: Sendable {
    let overview: CreatorOverview?
    let clips: [RankedClip]
    let views: [TrendPoint]
    let votes: [TrendPoint]
    let audience: Audience
}

enum ClipRanking: String, CaseIterable {
    case views, votes, comments

    var title: String { "By \(rawValue)" }
}

private struct RankedClips: Decodable { let clips: [RankedClip]? }
private struct Trend: Decodable { let data: [TrendPoint]? }

extension APIClient {
    func creatorReport(_ name: String, by ranking: ClipRanking, days: Int) async throws -> CreatorReport {
        async let overview = creatorOverview(name)
        async let clips: RankedClips = get(
            "creators/\(name)/analytics/clips", query: ["sort": ranking.rawValue, "limit": "10"]
        )
        async let views = trend(name, metric: "clip_views", days: days)
        async let votes = trend(name, metric: "votes", days: days)
        async let audience: Audience = get("creators/\(name)/analytics/audience", query: ["limit": "10"])
        return CreatorReport(
            overview: try await overview, clips: try await clips.clips ?? [], views: try await views,
            votes: try await votes, audience: try await audience
        )
    }

    /// Nil until clpr has built a summary for the creator.
    private func creatorOverview(_ name: String) async throws -> CreatorOverview? {
        do {
            return try await get("creators/\(name)/analytics/overview") as CreatorOverview
        } catch APIError.server(status: 404, _, _) {
            return nil
        }
    }

    private func trend(_ name: String, metric: String, days: Int) async throws -> [TrendPoint] {
        let found: Trend = try await get(
            "creators/\(name)/analytics/trends", query: ["metric": metric, "days": String(days)]
        )
        return found.data ?? []
    }
}

extension Double {
    /// A fraction as "4.25%".
    var percent: String { formatted(.percent.precision(.fractionLength(2))) }
}

struct CreatorAnalyticsView: View {
    let name: String
    let api: APIClient
    @State private var ranking = ClipRanking.views
    @State private var days = 30
    @Environment(\.dynamicTypeSize) private var typeSize

    private static let ranges = [(7, "7 days"), (30, "30 days"), (90, "90 days"), (365, "1 year")]

    var body: some View {
        Loaded(
            "analytics", version: days * 10 + (ClipRanking.allCases.firstIndex(of: ranking) ?? 0),
            load: { [api, name, ranking, days] in try await api.creatorReport(name, by: ranking, days: days) }
        ) { report in
            content(report.wrappedValue)
        }
        .navigationTitle("Analytics")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private func content(_ report: CreatorReport) -> some View {
        if report.overview == nil && report.clips.isEmpty {
            ScrollView {
                ContentUnavailableView {
                    Text("No analytics for \(name) yet").font(Theme.title)
                } description: {
                    Text("Analytics appear once clpr has tracked clips from this creator.").font(Theme.body)
                }
                .containerRelativeFrame(.vertical)
            }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(name).font(Theme.title).foregroundStyle(Theme.textPrimary).accessibilityAddTraits(.isHeader)
                    note("Performance metrics and insights for clips")
                    if let overview = report.overview {
                        figures(overview)
                    } else {
                        note("Summary not available yet. clpr hasn't built an overview for \(name), so the clips and trends below cover what has been tracked so far.")
                    }
                    topClips(report.clips)
                    trends(report)
                    audience(report.audience)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func figures(_ overview: CreatorOverview) -> some View {
        let figures: [(String, String, String)] = [
            ("Total clips", overview.totalClips.formatted(), "Clips on clpr"),
            ("Total views", overview.totalViews.formatted(), "Across all clips"),
            ("Total upvotes", overview.totalUpvotes.formatted(), "Community approval"),
            ("Total comments", overview.totalComments.formatted(), "Conversation"),
            ("Average engagement", overview.avgEngagementRate.percent, "Votes and comments for each view"),
            ("Followers", overview.followerCount.formatted(), "Community size"),
        ]
        let columns = typeSize.isAccessibilitySize ? 1 : 2
        // Not a lazy grid: it drops tiles that larger text pushes off the screen.
        return Grid(horizontalSpacing: 12, verticalSpacing: 12) {
            ForEach(Array(stride(from: 0, to: figures.count, by: columns)), id: \.self) { start in
                GridRow {
                    ForEach(figures[start..<start + columns], id: \.0) { title, value, explanation in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(title).font(Theme.body).foregroundStyle(Theme.textSecondary)
                            Text(value).font(Theme.rank).foregroundStyle(Theme.textPrimary)
                            Text(explanation).font(Theme.body).foregroundStyle(Theme.textSecondary)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .background(Theme.surface)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    @ViewBuilder private func topClips(_ clips: [RankedClip]) -> some View {
        heading("Top clips")
        Picker("Sort clips", selection: $ranking) {
            ForEach(ClipRanking.allCases, id: \.self) { Text($0.title) }
        }
        .pickerStyle(.segmented)
        if clips.isEmpty { note("No clips tracked yet.") }
        VStack(spacing: 0) {
            ForEach(clips) { ranked in
                NavigationLink(value: ranked.clip) {
                    LinkRow(title: ranked.clip.title, detail: ranked.detail, image: .some(ranked.clip.picture))
                }
                .buttonStyle(.plain)
                Rectangle().fill(Theme.border).frame(height: 1)
            }
        }
        .padding(.horizontal, -16)
    }

    @ViewBuilder private func trends(_ report: CreatorReport) -> some View {
        heading("Trends")
        Picker("Period", selection: $days) {
            ForEach(Self.ranges, id: \.0) { Text($0.1) }
        }
        .pickerStyle(.segmented)
        TrendChart(title: "Views over time", points: report.views, empty: "No view history recorded for this period yet.")
        TrendChart(title: "Votes over time", points: report.votes, empty: "No votes recorded for this period yet.")
    }

    @ViewBuilder private func audience(_ audience: Audience) -> some View {
        heading("Audience")
        if audience.totalViews == 0 {
            note("No audience data yet. It appears after clips gather some views.")
        } else {
            note("Based on \(audience.totalViews.formatted()) views from the last 90 days")
            shares("Devices", (audience.deviceTypes ?? []).map {
                ($0.deviceType.prefix(1).uppercased() + $0.deviceType.dropFirst(), $0.viewCount, $0.percentage)
            })
            shares("Top countries", (audience.topCountries ?? []).map { ($0.name, $0.viewCount, $0.percentage) })
        }
    }

    /// Named parts of the views, each with a bar for its share.
    @ViewBuilder private func shares(_ title: String, _ parts: [(String, Int, Double)]) -> some View {
        Text(title).font(Theme.title).foregroundStyle(Theme.textSecondary).accessibilityAddTraits(.isHeader)
        ForEach(parts, id: \.0) { name, views, percentage in
            VStack(alignment: .leading, spacing: 4) {
                Text("\(name) · \((percentage / 100).formatted(.percent.precision(.fractionLength(1)))) · \(views.counted("view"))")
                    .font(Theme.body)
                    .foregroundStyle(Theme.textPrimary)
                Theme.surface
                    .frame(height: 8)
                    .overlay(alignment: .leading) {
                        GeometryReader { Theme.action.frame(width: $0.size.width * min(percentage, 100) / 100) }
                    }
                    .accessibilityHidden(true)
            }
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(Theme.title).foregroundStyle(Theme.textPrimary).padding(.top, 12).accessibilityAddTraits(.isHeader)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(Theme.body).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// A bar for each day, and the same in words underneath.
struct TrendChart: View {
    let title: String
    let points: [TrendPoint]
    let empty: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(Theme.title).foregroundStyle(Theme.textSecondary).accessibilityAddTraits(.isHeader)
            if !points.isEmpty {
                Chart(points) { point in
                    BarMark(x: .value("Day", point.date, unit: .day), y: .value("Count", point.value))
                        .foregroundStyle(Theme.action)
                        .accessibilityLabel(point.day)
                        .accessibilityValue(point.value.formatted())
                }
                .frame(height: 180)
                .accessibilityLabel(title)
            }
            Text(points.isEmpty ? empty : points.summary)
                .font(Theme.body)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
