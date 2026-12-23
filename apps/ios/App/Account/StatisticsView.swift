import SwiftUI

struct StatisticsView: View {
    let api: APIClient
    @Environment(Session.self) private var session

    var body: some View {
        Group {
            if let id = session.account?.id { numbers(for: id) }
        }
        .navigationTitle("Your statistics")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func numbers(for user: UUID) -> some View {
        Loaded("statistics") { [api] in
            async let statistics = api.statistics()
            async let reputation = api.reputation(user)
            return (statistics: try await statistics, reputation: try await reputation)
        } content: { found in
            let (statistics, reputation) = found.wrappedValue
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    SectionTitle("Reputation")
                    totals([
                        ("Rank", reputation.rank),
                        ("Uppies", (reputation.karmaPoints ?? 0).formatted()),
                        ("Trust score", (reputation.trustScore ?? 0).formatted()),
                        ("Engagement", (reputation.engagementScore ?? 0).formatted()),
                    ])
                    SectionTitle("Badges")
                    let badges = reputation.badges ?? []
                    if badges.isEmpty { note("No badges yet.") }
                    ForEach(badges) { row($0) }
                    Divide()
                    SectionTitle("Activity")
                    if let statistics {
                        totals([
                            ("Clips upvoted", statistics.clipsUpvoted.formatted()),
                            ("Clips downvoted", statistics.clipsDownvoted.formatted()),
                            ("Comments", statistics.commentsPosted.formatted()),
                            ("Clips saved", statistics.clipsFavorited.formatted()),
                            ("Searches", statistics.searchesPerformed.formatted()),
                            ("Days active", statistics.daysActive.formatted()),
                            ("Uppies earned", statistics.totalKarmaEarned.formatted()),
                            ("Last active", statistics.lastActiveAt?.formatted(date: .abbreviated, time: .omitted) ?? "Never"),
                        ])
                    } else {
                        note("No statistics yet. Your activity shows here once it's recorded.")
                    }
                }
                .padding(.bottom, 16)
            }
        }
    }

    private func totals(_ numbers: [(String, String)]) -> some View {
        VStack(spacing: 8) {
            ForEach(numbers, id: \.0) { TotalRow(name: $0.0, value: $0.1) }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private func row(_ badge: Reputation.Badge) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(badge.icon ?? "").font(Theme.title).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(badge.name).font(Theme.title).foregroundStyle(Theme.textPrimary)
                Text(badge.description).font(Theme.body).foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(Theme.body)
            .foregroundStyle(Theme.textSecondary)
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
    }
}
