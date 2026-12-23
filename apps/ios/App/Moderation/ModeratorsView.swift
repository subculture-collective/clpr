import SwiftUI

private struct ModeratorList: Decodable, Sendable {
    let items: [AdminUser]?
    let page: Int
    let totalPages: Int
}

private struct NewModerator: Encodable {
    let userId: String
    let reason: String?
}

extension APIClient {
    func moderators(page: Int) async throws -> Page<AdminUser, Int> {
        let found: ModeratorList = try await get("admin/moderators", query: ["page": String(page), "limit": "25"])
        return Page(items: found.items ?? [], next: found.page < found.totalPages ? page + 1 : nil)
    }

    func addModerator(_ id: UUID, reason: String) async throws {
        try await send(
            .post, "admin/moderators", body: NewModerator(userId: id.path, reason: reason.isEmpty ? nil : reason)
        )
    }

    func confirmModerator(_ id: UUID) async throws {
        try await send(.patch, "admin/moderators/\(id.path)", body: ["reason": "Platform moderator access reviewed"])
    }

    func revokeModerator(_ id: UUID) async throws {
        try await send(.delete, "admin/moderators/\(id.path)", body: ["reason": "Platform moderator access revoked"])
    }
}

/// Who can moderate all of clpr.
struct ModeratorsView: View {
    let api: APIClient
    @Environment(Session.self) private var session
    @State private var confirmation: Confirmation?
    @State private var isAdding = false

    var body: some View {
        PagedList(
            ListCopy(items: "moderators", emptyTitle: "No moderators", emptyAdvice: "Add someone with the plus button."),
            version: session.moderationVersion,
            fetch: { [api] in try await api.moderators(page: $0 ?? 1) }
        ) { _, moderator in
            row(moderator)
        }
        .navigationTitle("Moderators")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Add moderator", systemImage: "plus") { isAdding = true } }
        .sheet(isPresented: $isAdding) { AddModeratorSheet() }
        .confirms($confirmation)
    }

    private func row(_ moderator: AdminUser) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(moderator.displayName).font(Theme.title).foregroundStyle(Theme.textPrimary)
                Text("@\(moderator.username)").font(Theme.data).foregroundStyle(Theme.textTertiary)
            }
            .accessibilityElement(children: .combine)
            ButtonRow {
                Button("Confirm access") {
                    session.decide("Couldn't confirm their access.") { [id = moderator.id] in
                        try await session.api.confirmModerator(id)
                        session.show("Access confirmed.")
                    }
                }
                .buttonStyle(.secondary)
                .accessibilityLabel("Confirm access for \(moderator.displayName)")
                Button("Revoke") {
                    confirmation = Confirmation(
                        title: "Revoke moderator access?",
                        message: "\(moderator.displayName) will lose site-wide moderator access.",
                        button: "Revoke", failure: "Couldn't revoke their access."
                    ) { [session, id = moderator.id] in
                        try await session.api.revokeModerator(id)
                        session.show("Access revoked.")
                    }
                }
                .buttonStyle(.secondary)
                .accessibilityLabel("Revoke \(moderator.displayName)")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
    }
}

/// The website asks for a user ID; a phone can search for the person instead.
private struct AddModeratorSheet: View {
    @Environment(Session.self) private var session
    @State private var text = ""
    @State private var found: [AdminUser] = []
    @State private var chosen: AdminUser?
    @State private var reason = ""

    var body: some View {
        NavigationStack {
            FormSheet(
                heading: "Add moderator", action: "Add", failure: "Couldn't add them", isComplete: chosen != nil,
                save: {
                    guard let chosen else { return }
                    try await session.api.addModerator(chosen.id, reason: reason.trimmed)
                    session.show("\(chosen.displayName) is now a moderator.")
                    session.moderationVersion += 1
                }
            ) {
                Section {
                    FormField("Search by username", text: $text, limit: 50)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    ForEach(found) { person in
                        Button {
                            chosen = person
                        } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(person.displayName).foregroundStyle(Theme.textPrimary)
                                    Text("@\(person.username)").font(Theme.data).foregroundStyle(Theme.textSecondary)
                                }
                                Spacer()
                                if chosen?.id == person.id { Image(systemName: "checkmark").foregroundStyle(Theme.link) }
                            }
                        }
                        .accessibilityAddTraits(chosen?.id == person.id ? .isSelected : [])
                    }
                }
                Section {
                    FormField("Reason (optional)", text: $reason, limit: 500)
                } footer: {
                    FormNote(
                        chosen.map { "\($0.displayName) will be able to moderate all of clpr." }
                            ?? "Choose the person to add."
                    )
                }
            }
        }
        .task(id: text) {
            let search = text.trimmed
            guard search.count >= 2 else { return found = [] }
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            let people = try? await session.api.people(search: search, role: "user", perPage: 10).users
            found = people ?? []
        }
    }
}
