import SwiftUI

struct PendingSubmission: Decodable, Identifiable, Sendable, Hashable {
    struct Submitter: Decodable, Sendable, Hashable {
        let username: String
        let displayName: String?
        let karmaPoints: Int?
        let role: String?
    }

    let id: UUID
    let twitchClipId: String
    /// The clip's page where it came from. Empty for a video that was uploaded to clpr.
    let twitchClipUrl: String
    let title: String?
    let customTitle: String?
    let broadcasterNameOverride: String?
    let broadcasterName: String?
    let creatorName: String?
    let gameName: String?
    let tags: [String]?
    let isNsfw: Bool
    let submissionReason: String?
    let thumbnailUrl: String?
    let duration: Double?
    let viewCount: Int
    let createdAt: Date
    let user: Submitter?
    var sourceType: String?
    var sourcePlatform: String?

    var shownTitle: String {
        [customTitle, title].compactMap(\.self).first { !$0.isEmpty } ?? "Untitled"
    }

    var submitter: String { user.map { $0.displayName ?? $0.username } ?? "Unknown" }

    /// What the player needs to show it before it is a clip.
    var clip: Clip {
        Clip(
            id: id, twitchClipId: twitchClipId, twitchClipUrl: URL(string: twitchClipUrl), title: shownTitle,
            creatorName: creatorName ?? "", broadcasterName: broadcasterNameOverride ?? broadcasterName ?? "",
            broadcasterId: nil, gameName: gameName, gameId: nil, thumbnailUrl: thumbnailUrl.flatMap(URL.init),
            duration: duration, viewCount: viewCount, voteScore: 0, createdAt: createdAt, isNsfw: isNsfw,
            transcriptSnippet: nil, sourceType: sourceType, sourcePlatform: sourcePlatform
        )
    }
}

extension APIClient {
    /// Submissions that are waiting for a decision.
    func pendingSubmissions(page: Int, limit: Int = 20) async throws -> AdminList<PendingSubmission> {
        try await get("admin/submissions", query: ["page": String(page), "limit": String(limit)])
    }

    func approve(submission id: UUID) async throws {
        try await send(.post, "admin/submissions/\(id.path)/approve")
    }

    func reject(submission id: UUID, reason: String) async throws {
        try await send(.post, "admin/submissions/\(id.path)/reject", body: ["reason": reason])
    }
}

struct PendingSubmissionsView: View {
    let api: APIClient
    @Environment(Session.self) private var session

    var body: some View {
        PagedList(
            ListCopy(items: "submissions", emptyTitle: "No pending submissions", emptyAdvice: "All caught up."),
            version: session.moderationVersion,
            fetch: { [api] in try await api.pendingSubmissions(page: $0 ?? 1).page }
        ) { _, submission in
            NavigationLink(value: ModerationRoute.submission(submission)) {
                LinkRow(
                    title: submission.shownTitle,
                    detail: "Submitted by \(submission.submitter) · \(submission.createdAt.moderationText)",
                    image: .some(submission.isNsfw ? nil : submission.clip.thumbnailUrl)
                )
            }
        }
        .navigationTitle("Submissions")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// One submission: play it, then decide.
struct PendingSubmissionView: View {
    let submission: PendingSubmission
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var isPlaying = false
    @State private var isRejecting = false
    @State private var isApproving = false

    var body: some View {
        ClipStage(clip: submission.clip, isPlaying: $isPlaying, recordsHistory: false) {
        } details: {
            ScrollView { facts }
        }
        .background(Theme.background)
        .navigationTitle("Submission")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $isRejecting) {
            RejectSubmissionSheet(submission: submission) { dismiss() }
        }
    }

    private var facts: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(submission.shownTitle)
                .font(Theme.title)
                .foregroundStyle(Theme.textPrimary)
                .accessibilityAddTraits(.isHeader)
            ButtonRow {
                Button("Approve") {
                    session.decide("Couldn't approve it.") {
                        isApproving = true
                        defer { isApproving = false }
                        try await session.api.approve(submission: submission.id)
                        session.show("Approved.")
                        dismiss()
                    }
                }
                .buttonStyle(.primary)
                Button("Reject") { isRejecting = true }.buttonStyle(.secondary)
            }
            .disabled(isApproving)
            if submission.isNsfw { FactRow("Rating", "Mature content") }
            if let reason = submission.submissionReason, !reason.isEmpty { FactRow("Why they sent it", reason) }
            FactRow("Submitted by", submitterText)
            if let name = submission.broadcasterName { FactRow("Broadcaster", name) }
            if let name = submission.broadcasterNameOverride { FactRow("Broadcaster, as submitted", name) }
            if let name = submission.creatorName { FactRow("Clipped by", name) }
            if let name = submission.gameName { FactRow("Twitch category", name) }
            if let tags = submission.tags, !tags.isEmpty { FactRow("Tags", tags.joined(separator: ", ")) }
            if submission.clip.origin == "Twitch" { FactRow("Twitch views", submission.viewCount.formatted()) }
            FactRow("Submitted", submission.createdAt.moderationText)
            if let origin = submission.clip.origin, let page = submission.clip.twitchClipUrl {
                Button("View on \(origin)") { openURL(page) }.buttonStyle(.secondary)
            }
        }
        .padding(16)
    }

    private var submitterText: String {
        var parts = [submission.submitter]
        if let karma = submission.user?.karmaPoints { parts.append("\(karma.formatted()) karma") }
        if let role = submission.user?.role, role != "user" { parts.append(role) }
        return parts.joined(separator: " · ")
    }
}

private struct RejectSubmissionSheet: View {
    let submission: PendingSubmission
    let done: () -> Void
    @Environment(Session.self) private var session
    @State private var reason = ""

    var body: some View {
        NavigationStack {
            FormSheet(
                heading: "Reject submission", action: "Reject", failure: "Couldn't reject it",
                isComplete: reason.trimmed.count >= 3,
                save: {
                    try await session.api.reject(submission: submission.id, reason: reason.trimmed)
                    session.show("Rejected.")
                    session.moderationVersion += 1
                    done()
                },
                explain: { session.staleMessage($0) }
            ) {
                Section {
                    FormField("Reason", text: $reason, limit: 1000, isLong: true)
                } footer: {
                    FormNote("\(submission.submitter) will see this reason.")
                }
            }
        }
    }
}
