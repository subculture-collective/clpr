import Foundation

struct Comment: Decodable, Identifiable, Sendable, Equatable {
    let id: UUID
    let userId: UUID
    var content: String
    var voteScore: Int
    var isEdited: Bool
    var isRemoved: Bool
    let createdAt: Date
    let authorUsername: String
    let authorDisplayName: String
    let authorAvatarUrl: String?
    let authorKarma: Int?
    let authorRole: String?
    var userVote: Int?
    var replyCount: Int?
    var replies: [Comment]?
    let isHiddenByCreatorModeration: Bool?
    let creatorModerationMessage: String?

    /// The server takes edits for this long.
    static let editWindow: TimeInterval = 15 * 60
    /// The longest the website accepts.
    static let maxLength = 5000
    /// The server refuses replies below this many levels, counting from zero.
    static let maxDepth = 9

    var children: [Comment] { replies ?? [] }
    var missingReplies: Int { max((replyCount ?? 0) - children.count, 0) }
    var isDeletedByAuthor: Bool { isRemoved && content == "[deleted]" }

    mutating func setVote(_ vote: Int) {
        voteScore += vote - (userVote ?? 0)
        userVote = vote == 0 ? nil : vote
    }

    mutating func add(replies found: [Comment]) {
        let known = Set(children.map(\.id))
        replies = children + found.filter { !known.contains($0.id) }
    }
}

enum CommentSort: String, CaseIterable, Identifiable {
    case best, top, new, old, controversial

    var id: Self { self }
    var title: String { rawValue.capitalized }
}

/// One line of a thread as it is drawn.
enum CommentLine: Identifiable, Equatable {
    case comment(Comment, depth: Int)
    /// Replies that the list didn't bring.
    case more(Comment, depth: Int)
    /// Replies too deep to indent further, which open on their own screen.
    case thread(Comment, depth: Int)
    case collapsed(Comment, depth: Int)

    /// Deeper replies would leave too little room for their text.
    static let indentLimit = 3

    var id: String {
        switch self {
        case .comment(let comment, _): comment.id.path
        case .more(let comment, _): "more-\(comment.id.path)"
        case .thread(let comment, _): "thread-\(comment.id.path)"
        case .collapsed(let comment, _): "collapsed-\(comment.id.path)"
        }
    }

    static func lines(_ comment: Comment, collapsed: Set<UUID>, depth: Int = 0) -> [CommentLine] {
        var found: [CommentLine] = [.comment(comment, depth: depth)]
        let total = comment.children.count + comment.missingReplies
        if total == 0 { return found }
        if collapsed.contains(comment.id) {
            found.append(.collapsed(comment, depth: depth + 1))
        } else if depth >= indentLimit {
            found.append(.thread(comment, depth: depth))
        } else {
            found += comment.children.flatMap { lines($0, collapsed: collapsed, depth: depth + 1) }
            if comment.missingReplies > 0 { found.append(.more(comment, depth: depth + 1)) }
        }
        return found
    }
}

extension [Comment] {
    func find(_ id: UUID) -> Comment? {
        for comment in self {
            if comment.id == id { return comment }
            if let found = comment.children.find(id) { return found }
        }
        return nil
    }

    /// How far below the top level a comment sits.
    func depth(of id: UUID) -> Int? {
        for comment in self {
            if comment.id == id { return 0 }
            if let found = comment.children.depth(of: id) { return found + 1 }
        }
        return nil
    }

    mutating func change(_ id: UUID, _ edit: (inout Comment) -> Void) {
        for index in indices {
            if self[index].id == id {
                edit(&self[index])
            } else if self[index].replies != nil {
                self[index].replies?.change(id, edit)
            }
        }
    }
}

extension APIClient {
    func comments(onClip id: UUID, sort: CommentSort, offset: Int) async throws -> Page<Comment, Int> {
        struct Answer: Decodable {
            let comments: [Comment]?
            let nextCursor: Int
            let hasMore: Bool
        }
        let found: Answer = try await get("clips/\(id.path)/comments", query: [
            "sort": sort.rawValue, "cursor": String(offset), "limit": "20", "include_replies": "true",
        ])
        return Page(items: found.comments ?? [], next: found.hasMore ? found.nextCursor : nil)
    }

    func replies(to id: UUID, offset: Int) async throws -> [Comment] {
        struct Answer: Decodable { let replies: [Comment]? }
        let found: Answer = try await get("comments/\(id.path)/replies", query: ["cursor": String(offset), "limit": "50"])
        return found.replies ?? []
    }

    func comment(onClip id: UUID, _ content: String, replyingTo parent: UUID?) async throws -> Comment {
        var body = ["content": content]
        if let parent { body["parent_comment_id"] = parent.path }
        return try await send(.post, "clips/\(id.path)/comments", body: body)
    }

    func edit(comment id: UUID, _ content: String) async throws {
        try await send(.put, "comments/\(id.path)", body: ["content": content])
    }

    func delete(comment id: UUID) async throws { try await send(.delete, "comments/\(id.path)") }

    /// 1, -1, or 0 to take the vote back.
    func vote(onComment id: UUID, _ vote: Int) async throws {
        try await send(.post, "comments/\(id.path)/vote", body: ["vote": vote])
    }
}
