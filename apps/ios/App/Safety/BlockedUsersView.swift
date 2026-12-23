import SwiftUI

struct BlockedUser: Decodable, Identifiable, Sendable {
    let id: UUID
    let username: String
    let displayName: String
    let avatarUrl: String?
}

extension APIClient {
    func block(_ id: UUID) async throws { try await send(.post, "users/\(id.path)/block") }

    func unblock(_ id: UUID) async throws { try await send(.delete, "users/\(id.path)/block") }

    func blockedUsers(offset: Int, limit: Int = 50) async throws -> Page<BlockedUser, Int> {
        struct Answer: Decodable {
            struct Pagination: Decodable { let total: Int }
            let data: [BlockedUser]?
            let pagination: Pagination
        }
        let found: Answer = try await get("users/me/blocked", query: ["offset": String(offset), "limit": String(limit)])
        let next = offset + (found.data?.count ?? 0)
        return Page(items: found.data ?? [], next: next < found.pagination.total ? next : nil)
    }
}

struct BlockedUsersView: View {
    @Environment(Session.self) private var session
    /// Unblocked rows stay until the list is reloaded, so a slip can be undone.
    @State private var unblocked: Set<UUID> = []

    var body: some View {
        let api = session.api
        PagedList(
            ListCopy(
                items: "blocked users", emptyTitle: "Nobody is blocked",
                emptyAdvice: "You can block someone from one of their comments."
            ),
            fetch: { try await api.blockedUsers(offset: $0 ?? 0) }
        ) { _, user in
            row(user)
        }
        .navigationTitle("Blocked users")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ user: BlockedUser) -> some View {
        let isBlocked = !unblocked.contains(user.id)
        return HStack(spacing: 12) {
            Avatar(url: user.avatarUrl.flatMap(URL.init), name: user.displayName)
            VStack(alignment: .leading, spacing: 4) {
                Text(user.displayName).font(Theme.title).foregroundStyle(Theme.textPrimary)
                Text("@\(user.username)").font(Theme.data).foregroundStyle(Theme.textTertiary)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            Button {
                toggle(user, block: !isBlocked)
            } label: {
                Text(isBlocked ? "Unblock" : "Block")
                    .font(Theme.title)
                    .foregroundStyle(Theme.link)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(.rect)
            }
            .accessibilityLabel("\(isBlocked ? "Unblock" : "Block") \(user.displayName)")
        }
        .padding(16)
    }

    private func toggle(_ user: BlockedUser, block: Bool) {
        let api = session.api
        let failure = block ? "Couldn't block \(user.displayName)." : "Couldn't unblock \(user.displayName)."
        session.perform("manage blocked users", failure: failure) {
            unblocked.formSymmetricDifference([user.id])
            do {
                if block { try await api.block(user.id) } else { try await api.unblock(user.id) }
            } catch {
                unblocked.formSymmetricDifference([user.id])
                throw error
            }
        }
    }
}
