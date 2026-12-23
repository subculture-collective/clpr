import SwiftUI

struct AdminTag: Decodable, Identifiable, Sendable {
    let id: UUID
    let slug: String
    let displayName: String
    let lane: String
    let usageCount: Int
    let suppressedAt: Date?

    var detail: String {
        let parts: [String?] = [lane.capitalized, usageCount.counted("use"), suppressedAt == nil ? nil : "Hidden"]
        return parts.compactMap(\.self).joined(separator: " · ")
    }
}

/// Tags that match one of these are never made.
struct BlockedPattern: Decodable, Identifiable, Sendable {
    let id: UUID
    let pattern: String
    let reason: String?
}

/// A tag people made that enough of them use to be offered to clpr's own tagging.
struct TagPromotion: Decodable, Identifiable, Sendable {
    let id: UUID
    let tagSlug: String
    let uniqueUsers: Int
    let usageCount: Int
}

extension APIClient {
    func adminTags() async throws -> [AdminTag] {
        struct Found: Decodable { let tags: [AdminTag]? }
        let found: Found = try await get("admin/tags")
        return found.tags ?? []
    }

    func blockedPatterns() async throws -> [BlockedPattern] {
        let found: Envelope<[BlockedPattern]?> = try await get("admin/tags/blacklist")
        return found.data ?? []
    }

    func hide(tag id: UUID, reason: String) async throws {
        try await send(.post, "admin/tags/suppressions/\(id.path)", body: ["reason": reason])
    }

    func restore(tag id: UUID) async throws {
        try await send(.delete, "admin/tags/suppressions/\(id.path)")
    }

    func block(pattern: String, reason: String) async throws {
        var body = ["pattern": pattern]
        body["reason"] = reason.nonEmpty
        try await send(.post, "admin/tags/blacklist", body: body)
    }

    func tagPromotions(page: Int) async throws -> Page<TagPromotion, Int> {
        struct Found: Decodable {
            let items: [TagPromotion]?
            let page: Int
            let total: Int
            let totalPages: Int
        }
        let found: Found = try await get(
            "admin/tags/promotion-queue", query: ["status": "pending", "page": String(page), "limit": "50"]
        )
        return Page(items: found.items ?? [], next: found.page < found.totalPages ? found.page + 1 : nil)
    }

    /// How many are waiting.
    func tagPromotionCount() async throws -> Int {
        struct Found: Decodable { let total: Int }
        let found: Found = try await get("admin/tags/promotion-queue", query: ["status": "pending", "limit": "1"])
        return found.total
    }
}

struct TagsAdminView: View {
    private enum Which: String, CaseIterable {
        case tags = "Tags"
        case patterns = "Blocked patterns"
    }

    let api: APIClient
    @State private var which = Which.tags

    var body: some View {
        VStack(spacing: 0) {
            SegmentPicker(title: "Show", choice: $which) { $0.rawValue }
            switch which {
            case .tags: TagList(api: api)
            case .patterns: PatternList(api: api)
            }
        }
        .background(Theme.background)
        .navigationTitle("Tags")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct TagList: View {
    let api: APIClient
    @Environment(Session.self) private var session
    @State private var text = ""
    @State private var hiding: AdminTag?

    var body: some View {
        Loaded("tags", version: session.moderationVersion, load: { [api] in try await api.adminTags() }) { $tags in
            let found = text.isEmpty
                ? tags : tags.filter { $0.displayName.localizedCaseInsensitiveContains(text) || $0.slug.localizedCaseInsensitiveContains(text) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    SearchField(prompt: "Filter tags", text: $text) {}
                    if found.isEmpty {
                        Text("No tags match.").font(Theme.body).foregroundStyle(Theme.textSecondary).padding(16)
                    }
                    ForEach(found) { row($0) }
                }
            }
        }
        .sheet(item: $hiding) { HideTagForm(api: api, tag: $0) }
    }

    private func row(_ tag: AdminTag) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(tag.displayName).font(Theme.title).foregroundStyle(Theme.textPrimary)
                Text(tag.detail).font(Theme.body).foregroundStyle(Theme.textSecondary)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            if tag.suppressedAt == nil {
                Button("Hide") { hiding = tag }.accessibilityLabel("Hide \(tag.displayName)")
            } else {
                Button("Restore") { restore(tag) }.accessibilityLabel("Restore \(tag.displayName)")
            }
        }
        .buttonStyle(.secondary)
        .padding(16)
    }

    private func restore(_ tag: AdminTag) {
        session.decide("Couldn't restore the tag.") {
            try await api.restore(tag: tag.id)
            session.show("Tag restored.")
        }
    }
}

private struct HideTagForm: View {
    let api: APIClient
    let tag: AdminTag
    @Environment(Session.self) private var session
    @State private var reason = ""

    var body: some View {
        NavigationStack {
            FormSheet(
                heading: "Hide tag", action: "Hide", failure: "Couldn't hide the tag.",
                isComplete: !reason.trimmed.isEmpty,
                save: {
                    try await api.hide(tag: tag.id, reason: reason.trimmed)
                    session.show("Tag hidden.")
                    session.moderationVersion += 1
                },
                explain: { $0.complaint }
            ) {
                Section {
                    Text(tag.displayName).font(Theme.title)
                    FormField("Reason", text: $reason, limit: 500, isLong: true)
                } footer: {
                    FormNote("It stops showing on clpr. You can restore it here.")
                }
            }
        }
    }
}

private struct PatternList: View {
    let api: APIClient
    @Environment(Session.self) private var session
    @State private var isAdding = false
    @State private var confirmation: Confirmation?

    var body: some View {
        Loaded("blocked patterns", version: session.moderationVersion, load: { [api] in try await api.blockedPatterns() }) { $patterns in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    Button("Add pattern") { isAdding = true }.buttonStyle(.primary).padding(16)
                    if patterns.isEmpty {
                        Text("No patterns are blocked.").font(Theme.body).foregroundStyle(Theme.textSecondary).padding(16)
                    }
                    ForEach(patterns) { row($0) }
                }
            }
        }
        .sheet(isPresented: $isAdding) { PatternForm(api: api) }
        .confirms($confirmation)
    }

    private func row(_ pattern: BlockedPattern) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(pattern.pattern).font(Theme.title).foregroundStyle(Theme.textPrimary)
                if let reason = pattern.reason?.nonEmpty {
                    Text(reason).font(Theme.body).foregroundStyle(Theme.textSecondary)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            Button("Delete") { confirmDelete(pattern) }
                .buttonStyle(.secondary)
                .accessibilityLabel("Delete pattern \(pattern.pattern)")
        }
        .padding(16)
    }

    private func confirmDelete(_ pattern: BlockedPattern) {
        confirmation = Confirmation(
            title: "Delete the pattern \(pattern.pattern)?", message: "Tags that match it can be added again.",
            button: "Delete", failure: "Couldn't delete the pattern."
        ) {
            try await api.send(.delete, "admin/tags/blacklist/\(pattern.id.path)")
            session.show("Pattern deleted.")
        }
    }
}

private struct PatternForm: View {
    let api: APIClient
    @Environment(Session.self) private var session
    @State private var pattern = ""
    @State private var reason = ""

    var body: some View {
        NavigationStack {
            FormSheet(
                heading: "Add pattern", action: "Add", failure: "Couldn't add the pattern.",
                isComplete: pattern.trimmed.count >= 2,
                save: {
                    try await api.block(pattern: pattern.trimmed, reason: reason.trimmed)
                    session.show("Pattern added.")
                    session.moderationVersion += 1
                },
                explain: { $0.complaint }
            ) {
                Section {
                    FormField("Pattern", text: $pattern, limit: 50)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    FormField("Reason (optional)", text: $reason, limit: 500)
                } footer: {
                    FormNote("* stands for any letters and ? for one, so spam* blocks spam and spammer.")
                }
            }
        }
    }
}

struct TagPromotionView: View {
    let api: APIClient
    @Environment(Session.self) private var session
    @State private var confirmation: Confirmation?

    var body: some View {
        PagedList(
            ListCopy(
                items: "promotions", emptyTitle: "No pending promotions",
                emptyAdvice: "Community tags appear here once at least 3 people use them on at least 5 clips."
            ),
            version: session.moderationVersion,
            header: AnyView(
                Text("Review community tags that crossed the usage threshold. Approved tags become available for AI assignment.")
                    .font(Theme.body)
                    .foregroundStyle(Theme.textSecondary)
                    .padding(16)
            ),
            fetch: { [api] (page: Int?) in try await api.tagPromotions(page: page ?? 1) }
        ) { _, promotion in
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(promotion.tagSlug).font(Theme.title).foregroundStyle(Theme.textPrimary)
                    Text("\(promotion.uniqueUsers) people · \(promotion.usageCount.counted("use"))")
                        .font(Theme.body)
                        .foregroundStyle(Theme.textSecondary)
                }
                .accessibilityElement(children: .combine)
                ButtonRow {
                    Button("Approve") { confirm(promotion, approve: true) }
                        .buttonStyle(.primary)
                        .accessibilityLabel("Approve \(promotion.tagSlug)")
                    Button("Reject") { confirm(promotion, approve: false) }
                        .buttonStyle(.secondary)
                        .accessibilityLabel("Reject \(promotion.tagSlug)")
                }
            }
            .padding(16)
        }
        .navigationTitle("Tag promotion")
        .navigationBarTitleDisplayMode(.inline)
        .confirms($confirmation)
    }

    private func confirm(_ promotion: TagPromotion, approve: Bool) {
        confirmation = Confirmation(
            title: "\(approve ? "Approve" : "Reject") \(promotion.tagSlug)?",
            message: approve ? "clpr's tagging can then put it on clips." : "It leaves this list and stays a community tag.",
            button: approve ? "Approve" : "Reject", isHarmful: !approve,
            failure: "Couldn't \(approve ? "approve" : "reject") the tag."
        ) {
            try await api.send(.post, "admin/tags/promotion-queue/\(promotion.id.path)/\(approve ? "approve" : "reject")")
            session.show(approve ? "Tag approved." : "Tag rejected.")
        }
    }
}
