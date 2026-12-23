import SwiftUI

/// The person whose history the audit log is narrowed to.
struct AuditSubject: Hashable, Sendable {
    let id: UUID
    let name: String
}

struct AuditEntry: Decodable, Identifiable, Sendable {
    struct Person: Decodable, Sendable {
        let id: UUID?
        let username: String?
    }

    let id: UUID
    let action: String
    let entityType: String?
    let actor: Person?
    let target: Person?
    let reason: String?
    let createdAt: Date

    var title: String { AuditAction(rawValue: action)?.title ?? action.replacing("_", with: " ").capitalized }

    var detail: String {
        [
            actor?.username.flatMap { $0.isEmpty ? nil : "By \($0)" },
            target?.username.flatMap { $0.isEmpty ? nil : "About \($0)" }
                ?? entityType.map { $0.replacing("_", with: " ").capitalized },
            createdAt.moderationText,
        ].compactMap(\.self).joined(separator: " · ")
    }
}

/// The API's names, in the order and words of the website.
enum AuditAction: String, CaseIterable {
    case all = ""
    case banUser = "ban_user"
    case unbanUser = "unban_user"
    case suspendComments = "suspend_comment_privileges"
    case liftCommentSuspension = "lift_comment_suspension"
    case enableCommentReview = "enable_comment_review"
    case disableCommentReview = "disable_comment_review"
    case updateRole = "update_user_role"
    case updateKarma = "update_user_karma"
    case awardBadge = "award_badge"
    case removeBadge = "remove_badge"
    case approve
    case reject
    case resolveAppeal = "resolve_appeal"
    case addModerator = "add_moderator"
    case removeModerator = "remove_moderator"
    case updateModerator = "update_moderator_permissions"
    case clipHidden = "clip_hidden"
    case clipUnhidden = "clip_unhidden"
    case clipDetails = "clip_metadata_updated"
    case dmcaReceived = "dmca_notice_received"
    case dmcaReviewed = "dmca_notice_reviewed"
    case dmcaTakedown = "dmca_takedown_processed"
    case dmcaStrike = "dmca_strike_issued"
    case dmcaSuspended = "dmca_user_suspended"
    case dmcaTerminated = "dmca_user_terminated"
    case dmcaCounterReceived = "dmca_counter_notice_received"
    case dmcaCounterForwarded = "dmca_counter_notice_forwarded"
    case dmcaReinstated = "dmca_content_reinstated"
    case dmcaLawsuit = "dmca_lawsuit_filed"
    case deletionRequested = "account_deletion_requested"
    case deletionCancelled = "account_deletion_cancelled"

    var title: String {
        switch self {
        case .all: "All actions"
        case .banUser: "User banned"
        case .unbanUser: "User unbanned"
        case .suspendComments: "Comment privileges suspended"
        case .liftCommentSuspension: "Comment suspension lifted"
        case .enableCommentReview: "Comment review turned on"
        case .disableCommentReview: "Comment review turned off"
        case .updateRole: "User role changed"
        case .updateKarma: "User karma changed"
        case .awardBadge: "Badge awarded"
        case .removeBadge: "Badge removed"
        case .approve: "Submission approved"
        case .reject: "Submission rejected"
        case .resolveAppeal: "Appeal resolved"
        case .addModerator: "Channel moderator added"
        case .removeModerator: "Channel moderator removed"
        case .updateModerator: "Channel moderator role changed"
        case .clipHidden: "Clip hidden"
        case .clipUnhidden: "Clip unhidden"
        case .clipDetails: "Clip details updated"
        case .dmcaReceived: "DMCA notice received"
        case .dmcaReviewed: "DMCA notice reviewed"
        case .dmcaTakedown: "DMCA takedown processed"
        case .dmcaStrike: "DMCA strike issued"
        case .dmcaSuspended: "DMCA user suspended"
        case .dmcaTerminated: "DMCA user terminated"
        case .dmcaCounterReceived: "DMCA counter-notice received"
        case .dmcaCounterForwarded: "DMCA counter-notice forwarded"
        case .dmcaReinstated: "DMCA content reinstated"
        case .dmcaLawsuit: "DMCA lawsuit filed"
        case .deletionRequested: "Account deletion requested"
        case .deletionCancelled: "Account deletion cancelled"
        }
    }
}

enum AuditPeriod: Int, CaseIterable {
    case week = 7
    case month = 30
    case year = 365
    case all = 0

    var title: String {
        switch self {
        case .week: "Last 7 days"
        case .month: "Last 30 days"
        case .year: "Last year"
        case .all: "All time"
        }
    }

    var start: String? {
        self == .all ? nil : Date.now.addingTimeInterval(-Double(rawValue) * 86_400).formatted(.iso8601)
    }
}

extension APIClient {
    /// The cursor is how many entries to skip.
    func auditLog(
        action: AuditAction, period: AuditPeriod, search: String, about: UUID?, offset: Int
    ) async throws -> Page<AuditEntry, Int> {
        struct Found: Decodable {
            let logs: [AuditEntry]?
            let total: Int
            let limit: Int
            let offset: Int
        }
        var query = ["limit": "50", "offset": String(offset)]
        if action != .all { query["action"] = action.rawValue }
        query["startDate"] = period.start
        if !search.isEmpty { query["search"] = search }
        query["target"] = about?.path
        let found: Found = try await get("moderation/audit-logs", query: query)
        let next = found.offset + found.limit
        return Page(items: found.logs ?? [], next: next < found.total ? next : nil)
    }
}

struct AuditLogView: View {
    let api: APIClient
    let subject: AuditSubject?
    @State private var action = AuditAction.all
    @State private var period = AuditPeriod.month
    @State private var text = ""
    @State private var search = ""

    var body: some View {
        VStack(spacing: 0) {
            SearchField(prompt: "Search reasons", text: $text) { search = text.trimmed }
                .onChange(of: text) { if text.isEmpty { search = "" } }
            VStack(alignment: .leading, spacing: 0) {
                if let subject {
                    Text("About \(subject.name)").font(Theme.body).foregroundStyle(Theme.textSecondary)
                }
                FilterMenu(title: "Action", choice: $action) { $0.title }
                FilterMenu(title: "When", choice: $period) { $0.title }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            PagedList(
                ListCopy(items: "entries", emptyTitle: "No entries", emptyAdvice: "Nothing matches these filters."),
                fetch: { [api, action, period, search, subject] in
                    try await api.auditLog(
                        action: action, period: period, search: search, about: subject?.id, offset: $0 ?? 0
                    )
                }
            ) { _, entry in
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.title).font(Theme.title).foregroundStyle(Theme.textPrimary)
                    if let reason = entry.reason, !reason.isEmpty {
                        Text(reason).font(Theme.body).foregroundStyle(Theme.textSecondary)
                    }
                    Text(entry.detail).font(Theme.data).foregroundStyle(Theme.textTertiary)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .accessibilityElement(children: .combine)
            }
            .id("\(action.rawValue) \(period.rawValue) \(search)")
        }
        .background(Theme.background)
        .navigationTitle("Audit logs")
        .navigationBarTitleDisplayMode(.inline)
    }
}
