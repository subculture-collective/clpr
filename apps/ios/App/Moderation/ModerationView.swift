import SwiftUI

extension Account {
    var isAdmin: Bool { role == "admin" }
    var canModerate: Bool { isAdmin || role == "moderator" }
}

/// The screens behind the Moderation row on the You tab.
enum ModerationRoute: Hashable {
    case home
    case queue
    case reports
    case report(Report)
    case clips
    case clip(UUID)
    case comments
    case submissions
    case submission(PendingSubmission)
    case moderators
    case auditLog(about: AuditSubject?)
    case people
    case person(AdminUser)
    case personID(UUID)
    case analytics
    case collections
    case countdowns
    case topics
    case tags
    case tagPromotion
    case automation
    case sync
    case webhooks
}

struct ModerationDestination: View {
    let route: ModerationRoute
    let api: APIClient

    var body: some View {
        switch route {
        case .home: ModerationView(api: api)
        case .queue: ReviewQueueView(api: api)
        case .reports: ReportsView(api: api)
        case .report(let report): ReportView(api: api, report: report)
        case .clips: ModeratedClipsView(api: api)
        case .clip(let id): ClipDetailView(id: id, clip: nil, api: api)
        case .comments: ReviewQueueView(api: api, only: "comment")
        case .submissions: PendingSubmissionsView(api: api)
        case .submission(let submission): PendingSubmissionView(submission: submission)
        case .moderators: ModeratorsView(api: api)
        case .auditLog(let subject): AuditLogView(api: api, subject: subject)
        case .people: AdminPeopleView(api: api)
        case .person(let user): PersonView(user: user)
        case .personID(let id): FoundPersonView(api: api, id: id)
        case .analytics: PlatformAnalyticsView(api: api)
        case .collections: CollectionsAdminView(api: api)
        case .countdowns: CountdownsAdminView(api: api)
        case .topics: TopicsAdminView(api: api)
        case .tags: TagsAdminView(api: api)
        case .tagPromotion: TagPromotionView(api: api)
        case .automation: SmartPlaylistsView(api: api, owner: .platform)
        case .sync: SyncView(api: api)
        case .webhooks: WebhookFailuresView(api: api)
        }
    }
}

/// How much is waiting beside each section.
struct WaitingCounts: Sendable {
    var queue = 0
    var reports = 0
    var submissions = 0
    var removals = 0
    var promotions = 0
    var webhooks = 0
}

extension APIClient {
    /// A count that can't be loaded is left out.
    func waitingCounts(isAdmin: Bool) async -> WaitingCounts {
        async let queue = try? queueStats().totalPending
        async let reports = isAdmin ? (try? reports(status: "pending", type: nil, page: 1, limit: 1).meta.total) : nil
        async let submissions = try? pendingSubmissions(page: 1, limit: 1).meta.total
        async let removals = isAdmin ? (try? countdownRemovals().count) : nil
        async let promotions = isAdmin ? (try? tagPromotionCount()) : nil
        async let webhooks = isAdmin ? (try? webhookFailureCount()) : nil
        return await WaitingCounts(
            queue: queue ?? 0, reports: reports ?? 0, submissions: submissions ?? 0, removals: removals ?? 0,
            promotions: promotions ?? 0, webhooks: webhooks ?? 0
        )
    }
}

struct ModerationView: View {
    let api: APIClient
    @Environment(Session.self) private var session
    @State private var waiting = WaitingCounts()

    var body: some View {
        let isAdmin = session.account?.isAdmin == true
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if session.account?.canModerate == true {
                    if isAdmin {
                        heading("Overview")
                        row(.analytics, "Platform analytics", "Audience and platform health")
                    }
                    heading("Moderation")
                    row(.queue, "Review queue", "Prioritized moderation work", waiting: waiting.queue)
                    if isAdmin { row(.reports, "Reports", "User-submitted reports", waiting: waiting.reports) }
                    row(.clips, "Clips", "Review and manage clips")
                    row(.comments, "Comments", "Review community replies")
                    row(.submissions, "Submissions", "Approve community submissions", waiting: waiting.submissions)
                    if isAdmin { row(.moderators, "Moderators", "Roles and permissions") }
                    row(.auditLog(about: nil), "Audit logs", "Administrative activity")
                    heading("Discovery")
                    row(.collections, "Curated collections", "Featured clip collections")
                    if isAdmin {
                        row(.automation, "Playlist automation", "Rules for generated collections")
                        row(.countdowns, "Countdowns", "Exclusions and video takedowns", waiting: waiting.removals)
                    }
                    row(.topics, "Topics", "Editorial topic taxonomy")
                    if isAdmin {
                        row(.tags, "Tags", "Tag cleanup and blacklist")
                        row(.tagPromotion, "Tag promotion", "Review emerging tags", waiting: waiting.promotions)
                    }
                    heading("Operations")
                    if isAdmin { row(.people, "People", "Signed-in users, imported creators and staff") }
                    row(.sync, "Sync controls", "Twitch ingestion controls")
                    if isAdmin {
                        row(.webhooks, "Webhook failures", "Replay failed deliveries", waiting: waiting.webhooks)
                        Link(destination: URL(string: "https://clpr.tv/admin/api-docs")!) {
                            LinkRow(title: "API reference", detail: "Opens clpr.tv in your browser")
                        }
                        .buttonStyle(.plain)
                    }
                } else {
                    Text("This account can't use moderation tools.")
                        .font(Theme.body)
                        .foregroundStyle(Theme.textSecondary)
                        .padding(16)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
        .navigationTitle("Moderation")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: session.moderationVersion) { waiting = await api.waitingCounts(isAdmin: isAdmin) }
        .refreshable { waiting = await api.waitingCounts(isAdmin: isAdmin) }
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .font(Theme.title)
            .foregroundStyle(Theme.textSecondary)
            .padding(.horizontal, 16)
            .padding(.top, 24)
            .padding(.bottom, 8)
            .accessibilityAddTraits(.isHeader)
    }

    private func row(_ route: ModerationRoute, _ title: String, _ detail: String, waiting: Int = 0) -> some View {
        VStack(spacing: 0) {
            NavigationLink(value: route) {
                LinkRow(title: title, detail: waiting > 0 ? "\(waiting.formatted()) waiting" : detail)
            }
            .buttonStyle(.plain)
            Rectangle().fill(Theme.border).frame(height: 1)
        }
    }
}
