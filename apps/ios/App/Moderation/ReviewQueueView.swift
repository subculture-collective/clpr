import SwiftUI

struct FlaggedItem: Decodable, Identifiable, Sendable, Hashable {
    let id: UUID
    let contentType: String
    let contentId: UUID
    let reason: String
    let priority: Int
    let status: String
    let reportCount: Int?
    let autoFlagged: Bool?
    let confidenceScore: Double?
    let createdAt: Date
    let contentExcerpt: String?
    let contentAuthor: String?
    let contentUrl: String?

    /// The clip that a flagged comment is on, from a link like "/clip/<id>#comment-<id>".
    var commentClipID: UUID? {
        guard contentType == "comment", let path = contentUrl?.split(separator: "#").first else { return nil }
        return path.split(separator: "/").last.flatMap { UUID(uuidString: String($0)) }
    }

    var badges: String {
        var parts = [contentType.capitalized, "Priority \(priority)"]
        if autoFlagged == true {
            let score = confidenceScore.map { " (\(Int(($0 * 100).rounded()))%)" } ?? ""
            parts.append("Auto-flagged\(score)")
        }
        if let reportCount, reportCount > 0 { parts.append("\(reportCount) report\(reportCount == 1 ? "" : "s")") }
        return parts.joined(separator: " · ")
    }

    var removesContent: Bool { contentType == "clip" || contentType == "comment" }
}

struct ReviewStats: Decodable, Sendable {
    let totalPending: Int
    let totalApproved: Int
    let totalRejected: Int
    let highPriorityCount: Int

    var summary: String {
        "\(totalPending) pending · \(highPriorityCount) high priority · \(totalApproved) approved · \(totalRejected) rejected"
    }
}

struct BulkResult: Decodable, Sendable {
    let processed: Int
    let total: Int

    func message(_ outcome: String) -> String {
        var text = "\(processed) of \(total) items \(outcome)."
        let skipped = total - processed
        if skipped > 0 {
            text += " \(skipped) skipped because \(skipped == 1 ? "it was" : "they were") no longer pending."
        }
        return text
    }
}

private struct Decision: Encodable { let reason: String? }

private struct BulkDecision: Encodable {
    let itemIds: [String]
    let action: String
}

extension APIClient {
    /// The API sends the 50 most pressing items.
    func queue(status: String, type: String?) async throws -> [FlaggedItem] {
        struct Found: Decodable { let data: [FlaggedItem]? }
        var query = ["status": status, "limit": "50"]
        query["type"] = type
        let found: Found = try await get("admin/moderation/queue", query: query)
        return found.data ?? []
    }

    func queueStats() async throws -> ReviewStats {
        let found: Envelope<ReviewStats> = try await get("admin/moderation/queue/stats")
        return found.data
    }

    func approve(queueItem id: UUID) async throws {
        try await send(.post, "admin/moderation/\(id.path)/approve")
    }

    func reject(queueItem id: UUID, reason: String) async throws {
        try await send(.post, "admin/moderation/\(id.path)/reject", body: Decision(reason: reason.isEmpty ? nil : reason))
    }

    /// `action` is "approve" or "reject".
    func decide(queueItems ids: [UUID], _ action: String) async throws -> BulkResult {
        try await send(.post, "admin/moderation/bulk", body: BulkDecision(itemIds: ids.map(\.path), action: action))
    }
}

enum ReviewStatus: String, CaseIterable {
    case pending, approved, rejected, escalated

    var title: String { rawValue.capitalized }
}

enum FlaggedType: String, CaseIterable {
    case all, comment, clip, user, submission

    var title: String { rawValue.capitalized }
}

private struct Queue: Sendable {
    let items: [FlaggedItem]
    let stats: ReviewStats?
}

/// Content that was flagged. Approve keeps it; Reject removes it.
struct ReviewQueueView: View {
    let api: APIClient
    /// "clip" or "comment" on the Clips and Comments screens.
    var only: String?
    @Environment(Session.self) private var session
    @State private var status = ReviewStatus.pending
    @State private var type = FlaggedType.all
    /// Nil unless several items are being chosen.
    @State private var chosen: Set<UUID>?
    @State private var rejecting: FlaggedItem?
    @State private var confirmation: Confirmation?

    private var title: String { only.map { "\($0.capitalized)s" } ?? "Review queue" }
    private var filter: String? { only ?? (type == .all ? nil : type.rawValue) }

    var body: some View {
        VStack(spacing: 0) {
            SegmentPicker(title: "Status", choice: $status) { $0.title }
            if only == nil {
                FilterMenu(title: "Content", choice: $type) { $0.title }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
            }
            Loaded("items", version: session.moderationVersion, load: { [api, status, filter] in
                async let items = api.queue(status: status.rawValue, type: filter)
                async let stats = try? api.queueStats()
                return try await Queue(items: items, stats: stats)
            }) { $queue in
                list(queue)
            }
            .id("\(status.rawValue) \(filter ?? "all")")
        }
        .background(Theme.background)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if status == .pending {
                Button(chosen == nil ? "Select" : "Done") { chosen = chosen == nil ? [] : nil }
            }
        }
        .onChange(of: status) { chosen = nil }
        .onChange(of: type) { chosen = nil }
        .onChange(of: session.moderationVersion) { if chosen != nil { chosen = [] } }
        .sheet(item: $rejecting) { RejectSheet(item: $0) }
        .confirms($confirmation)
    }

    private func list(_ queue: Queue) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let stats = queue.stats {
                    Text(stats.summary)
                        .font(Theme.data)
                        .foregroundStyle(Theme.textSecondary)
                        .padding(16)
                }
                ForEach(queue.items) { item in
                    row(item)
                    Rectangle().fill(Theme.border).frame(height: 1)
                }
            }
        }
        .overlay {
            if queue.items.isEmpty {
                ContentUnavailableView {
                    Text("Nothing here").font(Theme.title)
                } description: {
                    Text("No \(status.title.lowercased()) items in the queue.").font(Theme.body)
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let chosen { bulkBar(chosen, of: queue.items) }
        }
    }

    @ViewBuilder private func row(_ item: FlaggedItem) -> some View {
        if let chosen {
            let isChosen = chosen.contains(item.id)
            Button {
                self.chosen?.formSymmetricDifference([item.id])
            } label: {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: isChosen ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(isChosen ? Theme.link : Theme.textTertiary)
                    facts(item)
                }
                .padding(16)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isChosen ? .isSelected : [])
        } else {
            VStack(alignment: .leading, spacing: 12) {
                facts(item).accessibilityElement(children: .combine)
                if let clipID = item.commentClipID {
                    NavigationLink("Open comments", value: CommentsRoute(clipID: clipID)).buttonStyle(.secondary)
                } else if item.contentType == "clip" {
                    NavigationLink("Open clip", value: ModerationRoute.clip(item.contentId)).buttonStyle(.secondary)
                }
                if status == .pending {
                    ButtonRow {
                        Button("Approve") {
                            session.decide("Couldn't approve it.") {
                                try await session.api.approve(queueItem: item.id)
                                session.show("Approved.")
                            }
                        }
                        .buttonStyle(.primary)
                        Button("Reject") { rejecting = item }.buttonStyle(.secondary)
                    }
                }
            }
            .padding(16)
        }
    }

    private func facts(_ item: FlaggedItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(item.badges)
                .font(Theme.data)
                .foregroundStyle(item.priority >= 50 ? Theme.warning : Theme.textTertiary)
            Text("Reason: \(item.reason)").font(Theme.body).foregroundStyle(Theme.textPrimary)
            Text(item.contentExcerpt.map { "“\($0)”" } ?? "Content \(item.contentId.path)")
                .font(Theme.body)
                .foregroundStyle(Theme.textSecondary)
            Text([item.contentAuthor.map { "Posted by \($0)" }, item.createdAt.moderationText]
                .compactMap(\.self).joined(separator: " · "))
                .font(Theme.data)
                .foregroundStyle(Theme.textTertiary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func bulkBar(_ chosen: Set<UUID>, of items: [FlaggedItem]) -> some View {
        let all = Set(items.map(\.id))
        let ids = items.map(\.id).filter(chosen.contains)
        // Three buttons in one row are too narrow for their words.
        return VStack(spacing: 8) {
            Button(chosen == all ? "Clear all" : "Select all") { self.chosen = chosen == all ? [] : all }
                .buttonStyle(.secondary)
            ButtonRow {
                Button("Approve \(ids.count)") { decide(ids, "approve", "approved") }
                    .buttonStyle(.primary)
                    .disabled(ids.isEmpty)
                Button("Reject \(ids.count)") {
                    confirmation = Confirmation(
                        title: "Reject \(ids.count) item\(ids.count == 1 ? "" : "s")?",
                        message: "Rejecting removes the selected clips and comments from clpr.",
                        button: "Reject and remove", failure: "Couldn't reject them."
                    ) { [session] in
                        let result = try await session.api.decide(queueItems: ids, "reject")
                        session.show(result.message("rejected and removed"))
                    }
                }
                .buttonStyle(.secondary)
                .disabled(ids.isEmpty)
            }
        }
        .padding(16)
        .background(Theme.surface)
    }

    private func decide(_ ids: [UUID], _ action: String, _ outcome: String) {
        session.decide("Couldn't \(action) them.") {
            let result = try await session.api.decide(queueItems: ids, action)
            session.show(result.message(outcome))
        }
    }
}

private struct RejectSheet: View {
    let item: FlaggedItem
    @Environment(Session.self) private var session
    @State private var reason = ""

    var body: some View {
        NavigationStack {
            FormSheet(
                heading: "Reject \(item.contentType)", action: "Reject", failure: "Couldn't reject it",
                isComplete: true,
                save: {
                    try await session.api.reject(queueItem: item.id, reason: reason.trimmed)
                    session.show(item.removesContent ? "Rejected and removed." : "Rejected.")
                    session.moderationVersion += 1
                },
                explain: { session.staleMessage($0) }
            ) {
                Section {
                    FormField("Reason (optional)", text: $reason, limit: 1000, isLong: true)
                } footer: {
                    FormNote(
                        item.removesContent
                            ? "Rejecting removes this \(item.contentType) from clpr."
                            : "Rejecting closes this flag. It doesn't remove anything."
                    )
                }
            }
        }
    }
}
