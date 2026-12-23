import SwiftUI

/// The people who may see or change someone's playlist.
struct CollaboratorsView: View {
    let playlist: UUID
    let api: APIClient
    /// The owner and admins change who is here. Others who were added only look.
    let canManage: Bool
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var version = 0
    @State private var search = ""
    @State private var found: [Person] = []

    var body: some View {
        Group {
            if canManage {
                people
                    .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find people")
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .task(id: search) {
                        try? await Task.sleep(for: .milliseconds(300))
                        let text = search.trimmed
                        guard !Task.isCancelled, !text.isEmpty else { return }
                        if let people = try? await api.people(matching: text), !Task.isCancelled { found = people }
                    }
            } else {
                people
            }
        }
        .navigationTitle("People")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
    }

    private var people: some View {
        Loaded("people", version: version, load: { [api, playlist] in try await api.collaborators(of: playlist) }) { $people in
            List {
                if search.trimmed.isEmpty {
                    ForEach(people) { row($0) }
                        .onDelete(perform: canManage ? { offsets in offsets.map { people[$0] }.forEach(remove) } : nil)
                } else {
                    ForEach(found.filter { person in !people.contains { $0.userId == person.id } }) { person in
                        Menu { choices { add(person, $0) } } label: { PersonRow(person: person, detail: "Add") }
                    }
                    .listRowBackground(Theme.background)
                }
            }
            .listStyle(.plain)
            .themedForm()
            .overlay {
                if people.isEmpty, search.trimmed.isEmpty {
                    ContentUnavailableView {
                        Text("Nobody else yet").font(Theme.title)
                    } description: {
                        if canManage {
                            Text("Search for someone by name to let them see or change this playlist.").font(Theme.body)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func row(_ collaborator: Collaborator) -> some View {
        let person = PersonRow(person: collaborator.user, detail: collaborator.permission.title, isTappable: canManage)
        if canManage {
            Menu {
                choices { change(collaborator, $0) }
                Button("Remove", systemImage: "person.badge.minus", role: .destructive) { remove(collaborator) }
            } label: {
                person
            }
            .listRowBackground(Theme.background)
        } else {
            person.listRowBackground(Theme.background)
        }
    }

    private func choices(_ choose: @escaping (PlaylistDetail.Permission) -> Void) -> some View {
        ForEach(PlaylistDetail.Permission.allCases, id: \.self) { permission in
            Button(permission.title) { choose(permission) }
        }
    }

    private func add(_ person: Person, _ permission: PlaylistDetail.Permission) {
        search = ""
        perform("Couldn't add \(person.displayName).") {
            try await api.addCollaborator(person.id, permission, to: playlist)
        }
    }

    private func change(_ collaborator: Collaborator, _ permission: PlaylistDetail.Permission) {
        perform("Couldn't change what \(collaborator.user.displayName) can do.") {
            try await api.setPermission(permission, of: collaborator.userId, on: playlist)
        }
    }

    private func remove(_ collaborator: Collaborator) {
        perform("Couldn't remove \(collaborator.user.displayName).") {
            try await api.removeCollaborator(collaborator.userId, from: playlist)
        }
    }

    private func perform(_ failure: String, _ request: @escaping @MainActor () async throws -> Void) {
        session.perform("share playlists", failure: failure) {
            defer { version += 1 }
            try await request()
        }
    }
}

struct PersonRow: View {
    let person: Person
    let detail: String
    var isTappable = true

    var body: some View {
        HStack(spacing: 12) {
            Avatar(url: person.avatarUrl, name: person.displayName)
            VStack(alignment: .leading, spacing: 4) {
                Text(person.displayName).font(Theme.title).foregroundStyle(Theme.textPrimary)
                Text("@\(person.username)").font(Theme.data).foregroundStyle(Theme.textTertiary)
            }
            Spacer(minLength: 0)
            Text(detail).font(Theme.body).foregroundStyle(isTappable ? Theme.link : Theme.textSecondary)
        }
        .frame(minHeight: 44)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

struct Collaborator: Decodable, Identifiable, Sendable {
    let userId: UUID
    let user: Person
    let permission: PlaylistDetail.Permission

    var id: UUID { userId }
}

private struct NewCollaborator: Encodable {
    let userId: String
    let permission: PlaylistDetail.Permission
}

extension APIClient {
    func people(matching text: String) async throws -> [Person] {
        let found: ListEnvelope<Person> = try await get("users/autocomplete", query: ["q": text])
        return found.data ?? []
    }

    func collaborators(of playlist: UUID) async throws -> [Collaborator] {
        let found: ListEnvelope<Collaborator> = try await get("playlists/\(playlist.path)/collaborators")
        return found.data ?? []
    }

    func addCollaborator(_ person: UUID, _ permission: PlaylistDetail.Permission, to playlist: UUID) async throws {
        try await send(
            .post, "playlists/\(playlist.path)/collaborators",
            body: NewCollaborator(userId: person.path, permission: permission)
        )
    }

    func setPermission(_ permission: PlaylistDetail.Permission, of person: UUID, on playlist: UUID) async throws {
        try await send(
            .patch, "playlists/\(playlist.path)/collaborators/\(person.path)", body: ["permission": permission]
        )
    }

    func removeCollaborator(_ person: UUID, from playlist: UUID) async throws {
        try await send(.delete, "playlists/\(playlist.path)/collaborators/\(person.path)")
    }
}
