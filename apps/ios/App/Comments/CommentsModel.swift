import Foundation
import Observation

/// One clip's discussion, shared by its screen and the threads opened from it.
@MainActor
@Observable
final class CommentsModel {
    let clipID: UUID
    let api: APIClient
    private(set) var list: PagedListModel<Comment, Int>
    private(set) var sort = CommentSort.best
    /// The server still sends these people's comments, so the app hides them.
    var blocked: Set<UUID> = []
    var collapsed: Set<UUID> = []
    /// The newest comment posted to the top of the list, so the screen can show it.
    private(set) var postedOnTop: UUID?
    private let defaults: UserDefaults
    nonisolated static let draftsKey = "commentDrafts"

    init(clipID: UUID, api: APIClient, defaults: UserDefaults = .standard) {
        self.clipID = clipID
        self.api = api
        self.defaults = defaults
        list = Self.list(clipID, .best, api)
    }

    /// What was being written and not sent, kept on the device: one for the clip and one for each reply.
    func draft(replyingTo parent: UUID?) -> String {
        drafts[draftKey(parent)] ?? ""
    }

    func keep(_ text: String, replyingTo parent: UUID?) {
        var drafts = drafts
        drafts[draftKey(parent)] = text.isEmpty ? nil : text
        defaults.set(drafts, forKey: Self.draftsKey)
    }

    private var drafts: [String: String] {
        defaults.dictionary(forKey: Self.draftsKey) as? [String: String] ?? [:]
    }

    private func draftKey(_ parent: UUID?) -> String {
        [clipID, parent].compactMap { $0?.uuidString }.joined(separator: "/")
    }

    func show(_ sort: CommentSort) {
        guard sort != self.sort else { return }
        self.sort = sort
        list = Self.list(clipID, sort, api)
    }

    func change(_ id: UUID, _ edit: (inout Comment) -> Void) {
        list.update { $0.change(id, edit) }
    }

    func loadBlocked(isSignedIn: Bool) async {
        guard isSignedIn else { return blocked = [] }
        if let found = try? await api.blockedUsers(offset: 0, limit: 100) { blocked = Set(found.items.map(\.id)) }
    }

    /// Posts a new comment, or a reply to `parent`.
    func post(_ content: String, replyingTo parent: UUID?) async throws {
        let posted = try await api.comment(onClip: clipID, content, replyingTo: parent)
        guard let parent else {
            list.update { $0.insert(posted, at: 0) }
            return postedOnTop = posted.id
        }
        collapsed.remove(parent)
        change(parent) {
            $0.add(replies: [posted])
            $0.replyCount = ($0.replyCount ?? 0) + 1
        }
    }

    func loadReplies(to comment: Comment) async throws {
        let found = try await api.replies(to: comment.id, offset: comment.children.count)
        change(comment.id) {
            $0.add(replies: found)
            if found.isEmpty { $0.replyCount = $0.children.count }
        }
    }

    func vote(_ id: UUID, _ vote: Int) async throws {
        let previous = list.items.find(id)?.userVote ?? 0
        change(id) { $0.setVote(vote) }
        do {
            try await api.vote(onComment: id, vote)
        } catch {
            change(id) { $0.setVote(previous) }
            throw error
        }
    }

    private static func list(_ clipID: UUID, _ sort: CommentSort, _ api: APIClient) -> PagedListModel<Comment, Int> {
        PagedListModel { try await api.comments(onClip: clipID, sort: sort, offset: $0 ?? 0) }
    }
}
