import SwiftUI

struct AdminUser: Decodable, Identifiable, Sendable, Hashable {
    let id: UUID
    let username: String
    let displayName: String
    let email: String?
    let avatarUrl: URL?
    let karmaPoints: Int
    /// "user", "moderator", "admin" or "service".
    let role: String
    let accountStatus: String?
    let isBanned: Bool
    let commentSuspendedUntil: Date?
    let commentsRequireReview: Bool?
    let commentWarningCount: Int?
    let createdAt: Date
    let lastLoginAt: Date?

    var isSuspendedFromComments: Bool { commentSuspendedUntil.map { $0 > .now } ?? false }

    var status: String {
        isBanned ? "Banned" : accountStatus == "unclaimed" ? "Unclaimed" : "Active"
    }

    /// Where a promotion or demotion leads, and the words for it.
    var roleChange: (role: String, title: String)? {
        switch role {
        case "user": ("moderator", "Promote to moderator")
        case "moderator": ("user", "Demote to user")
        default: nil
        }
    }
}

struct PeopleList: Decodable, Sendable {
    struct Summary: Decodable, Sendable {
        let signedInUsers: Int
        let unclaimedCreators: Int
        let staff: Int
        let other: Int
    }

    let users: [AdminUser]?
    let total: Int
    let page: Int
    let perPage: Int
    let summary: Summary?

    var next: Int? { page * perPage < total ? page + 1 : nil }
}

/// Another person's public account.
struct PublicProfile: Decodable, Sendable {
    let username: String
}

private struct Karma: Encodable { let karmaPoints: Int }

private struct CommentSuspension: Encodable {
    let suspensionType: String
    let reason: String
    let durationHours: Int?
}

private struct CommentReview: Encodable {
    let requireReview: Bool
    let reason: String
}

extension APIClient {
    func people(
        search: String = "", role: String? = nil, status: String? = nil, page: Int = 1, perPage: Int = 25
    ) async throws -> PeopleList {
        var query = ["page": String(page), "per_page": String(perPage)]
        if !search.isEmpty { query["search"] = search }
        query["role"] = role
        query["status"] = status
        return try await get("admin/users", query: query)
    }

    func publicProfile(of id: UUID) async throws -> PublicProfile {
        let found: Envelope<PublicProfile> = try await get("users/\(id.path)")
        return found.data
    }

    /// The admin API has no lookup by ID, so this searches for the username, which others' names may contain.
    func person(_ id: UUID, username: String) async throws -> AdminUser {
        var page: Int? = 1
        while let number = page {
            let found = try await people(search: username, page: number, perPage: 100)
            if let person = found.users?.first(where: { $0.id == id }) { return person }
            page = found.next
        }
        throw APIError.server(status: 404, message: nil)
    }

    func setKarma(_ karma: Int, of id: UUID) async throws {
        try await send(.patch, "admin/users/\(id.path)/karma", body: Karma(karmaPoints: karma))
    }

    func setRole(_ role: String, of id: UUID) async throws {
        try await send(.patch, "admin/users/\(id.path)/role", body: ["role": role])
    }

    func ban(_ id: UUID, reason: String) async throws {
        try await send(.post, "admin/users/\(id.path)/ban", body: ["reason": reason])
    }

    func unban(_ id: UUID) async throws {
        try await send(.post, "admin/users/\(id.path)/unban")
    }

    /// `kind` is "warning", "temporary" or "permanent". Only a temporary one has a length.
    func suspendComments(of id: UUID, _ kind: String, hours: Int?, reason: String) async throws {
        try await send(
            .post, "admin/users/\(id.path)/suspend-comments",
            body: CommentSuspension(suspensionType: kind, reason: reason, durationHours: hours)
        )
    }

    func liftCommentSuspension(of id: UUID, reason: String) async throws {
        try await send(.post, "admin/users/\(id.path)/lift-comment-suspension", body: ["reason": reason])
    }

    func requireCommentReview(of id: UUID, _ required: Bool, reason: String) async throws {
        try await send(
            .post, "admin/users/\(id.path)/toggle-comment-review",
            body: CommentReview(requireReview: required, reason: reason)
        )
    }
}

enum RoleFilter: String, CaseIterable {
    case all, user, moderator, admin

    var title: String { rawValue.capitalized }
}

enum StatusFilter: String, CaseIterable {
    case all, active, banned, unclaimed

    var title: String { rawValue.capitalized }
}

struct AdminPeopleView: View {
    let api: APIClient
    @Environment(Session.self) private var session
    @State private var text = ""
    @State private var search = ""
    @State private var role = RoleFilter.all
    @State private var status = StatusFilter.all
    @State private var summary: PeopleList.Summary?

    var body: some View {
        VStack(spacing: 0) {
            SearchField(prompt: "Search by username or email", text: $text) { search = text.trimmed }
                .onChange(of: text) { if text.isEmpty { search = "" } }
            ButtonRow {
                FilterMenu(title: "Role", choice: $role) { $0.title }
                    .frame(maxWidth: .infinity, alignment: .leading)
                FilterMenu(title: "Status", choice: $status) { $0.title }
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 16)
            if let summary {
                Text(
                    "\(summary.signedInUsers) signed in · \(summary.unclaimedCreators) unclaimed creators · "
                        + "\(summary.staff) staff · \(summary.other) other"
                )
                .font(Theme.data)
                .foregroundStyle(Theme.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
            }
            PagedList(
                ListCopy(items: "people", emptyTitle: "Nobody found", emptyAdvice: "Try another search or filter."),
                version: session.moderationVersion,
                fetch: { [api, search, role, status] in
                    let found = try await api.people(
                        search: search, role: role == .all ? nil : role.rawValue,
                        status: status == .all ? nil : status.rawValue, page: $0 ?? 1
                    )
                    return Page(items: found.users ?? [], next: found.next)
                }
            ) { _, person in
                NavigationLink(value: ModerationRoute.person(person)) {
                    LinkRow(
                        title: person.displayName,
                        detail: "@\(person.username) · \(person.role.capitalized) · \(person.status)"
                    )
                }
            }
            .id("\(search) \(role.rawValue) \(status.rawValue)")
        }
        .background(Theme.background)
        .navigationTitle("People")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: session.moderationVersion) { summary = try? await api.people(perPage: 1).summary }
    }
}

struct SearchField: View {
    let prompt: String
    @Binding var text: String
    let search: () -> Void

    var body: some View {
        TextField(prompt, text: $text, prompt: Theme.placeholder(prompt))
            .font(Theme.body)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .submitLabel(.search)
            .onSubmit(search)
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(Theme.surface)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
    }
}

/// Opens a person when all that is known is their ID, as in a report.
struct FoundPersonView: View {
    let api: APIClient
    let id: UUID

    var body: some View {
        Loaded("people", load: { [api, id] in
            try await api.person(id, username: api.publicProfile(of: id).username)
        }) { $person in
            PersonView(user: person)
        }
        .navigationTitle("Person")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// One person's facts and what can be done about their account.
struct PersonView: View {
    @State var user: AdminUser
    @Environment(Session.self) private var session
    @State private var confirmation: Confirmation?
    @State private var form: PersonForm?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                facts
                if user.id == session.account?.id {
                    FormNote("You can't change your own account here.")
                } else if user.role == "admin" {
                    FormNote("Nobody can change an administrator's account here.")
                } else {
                    actions
                }
                NavigationLink(
                    "Audit log for \(user.displayName)",
                    value: ModerationRoute.auditLog(about: AuditSubject(id: user.id, name: user.displayName))
                )
                .buttonStyle(.secondary)
            }
            .padding(16)
        }
        .background(Theme.background)
        .navigationTitle(user.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: session.moderationVersion) {
            if let found = try? await session.api.person(user.id, username: user.username) { user = found }
        }
        .confirms($confirmation)
        .sheet(item: $form) { PersonFormSheet(user: user, form: $0) }
    }

    private var header: some View {
        HStack(spacing: 16) {
            Avatar(url: user.avatarUrl, name: user.displayName, size: 64)
            VStack(alignment: .leading, spacing: 4) {
                Text(user.displayName).font(Theme.title).foregroundStyle(Theme.textPrimary)
                Text("@\(user.username)").font(Theme.data).foregroundStyle(Theme.textTertiary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var facts: some View {
        FactRow("Role", user.role.capitalized)
        FactRow("Status", user.status)
        FactRow("Karma", user.karmaPoints.formatted())
        if let email = user.email { FactRow("Email", email) }
        FactRow("Joined", user.createdAt.formatted(date: .abbreviated, time: .omitted))
        if let seen = user.lastLoginAt { FactRow("Last signed in", seen.moderationText) }
        if user.isSuspendedFromComments, let until = user.commentSuspendedUntil {
            FactRow("Comments", "Suspended until \(until.moderationText)")
        }
        if user.commentsRequireReview == true { FactRow("Comment review", "Required") }
        if let warnings = user.commentWarningCount, warnings > 0 { FactRow("Warnings", warnings.formatted()) }
    }

    @ViewBuilder private var actions: some View {
        Button("Change karma") { form = .karma }.buttonStyle(.secondary)
        if let change = user.roleChange {
            Button(change.title) {
                confirmation = Confirmation(
                    title: "\(change.title)?",
                    message: "\(user.displayName) will have the \(change.role) role.",
                    button: change.title, failure: "Couldn't change the role."
                ) { [session, user] in
                    try await session.api.setRole(change.role, of: user.id)
                    session.show("\(user.displayName) is now a \(change.role).")
                }
            }
            .buttonStyle(.secondary)
        }
        Button(user.isSuspendedFromComments ? "Lift comment suspension" : "Suspend comments") {
            form = user.isSuspendedFromComments ? .lift : .suspend
        }
        .buttonStyle(.secondary)
        Button(user.commentsRequireReview == true ? "Stop reviewing comments" : "Review comments first") {
            form = .review
        }
        .buttonStyle(.secondary)
        if user.isBanned {
            Button("Unban") {
                confirmation = Confirmation(
                    title: "Unban \(user.displayName)?", message: "They can sign in and take part again.",
                    button: "Unban", isHarmful: false, failure: "Couldn't unban them."
                ) { [session, user] in
                    try await session.api.unban(user.id)
                    session.show("Unbanned \(user.displayName).")
                }
            }
            .buttonStyle(.secondary)
        } else {
            Button("Ban") { form = .ban }.buttonStyle(.secondary)
        }
    }
}

enum PersonForm: String, Identifiable {
    case karma, ban, suspend, lift, review

    var id: Self { self }
}

private struct PersonFormSheet: View {
    let user: AdminUser
    let form: PersonForm
    @Environment(Session.self) private var session
    @State private var text = ""
    @State private var kind = "temporary"
    @State private var hours = "24"

    private var name: String { user.displayName }
    private var reviews: Bool { user.commentsRequireReview == true }

    private var heading: String {
        switch form {
        case .karma: "Change karma"
        case .ban: "Ban \(name)"
        case .suspend: "Suspend comments"
        case .lift: "Lift suspension"
        case .review: reviews ? "Stop reviewing" : "Review comments"
        }
    }

    private var action: String {
        switch form {
        case .karma: "Save"
        case .ban: "Ban"
        case .suspend: "Suspend"
        case .lift: "Lift"
        case .review: reviews ? "Stop" : "Require"
        }
    }

    private var note: String {
        switch form {
        case .karma: "Sets \(name)'s karma. It is \(user.karmaPoints.formatted()) now."
        case .ban: "\(name) can't sign in or take part until someone unbans them."
        case .suspend:
            kind == "warning"
                ? "Records a warning on \(name)'s account."
                : "\(name) can't comment\(kind == "temporary" ? " for this long" : "")."
        case .lift: "\(name) can comment again."
        case .review:
            reviews
                ? "\(name)'s comments appear without waiting for a moderator."
                : "\(name)'s comments wait for a moderator before others see them."
        }
    }

    private var isComplete: Bool {
        switch form {
        case .karma: Int(text).map { (-1_000_000...1_000_000).contains($0) } ?? false
        case .ban, .review: text.trimmed.count >= 3
        case .suspend: text.trimmed.count >= 10 && (kind != "temporary" || Int(hours).map { (1...8760).contains($0) } ?? false)
        case .lift: text.trimmed.count >= 10
        }
    }

    var body: some View {
        NavigationStack {
            FormSheet(
                heading: heading, action: action, failure: "Couldn't update \(name)", isComplete: isComplete,
                save: {
                    try await save()
                    session.show("Saved \(name)'s account.")
                    session.moderationVersion += 1
                }
            ) {
                if form == .suspend {
                    Picker("Kind", selection: $kind) {
                        Text("Warning").tag("warning")
                        Text("Temporary").tag("temporary")
                        Text("Permanent").tag("permanent")
                    }
                    if kind == "temporary" {
                        LabeledContent("Hours") {
                            TextField("Hours", text: $hours).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                        }
                    }
                }
                Section {
                    if form == .karma {
                        FormField("Karma", text: $text, limit: 8).keyboardType(.numbersAndPunctuation)
                    } else {
                        FormField(
                            form == .lift || form == .suspend ? "Reason (10 characters or more)" : "Reason",
                            text: $text, limit: form == .lift ? 500 : 1000, isLong: true
                        )
                    }
                } footer: {
                    FormNote(note)
                }
            }
        }
    }

    private func save() async throws {
        let api = session.api
        let reason = text.trimmed
        switch form {
        case .karma: try await api.setKarma(Int(text) ?? 0, of: user.id)
        case .ban: try await api.ban(user.id, reason: reason)
        case .suspend:
            try await api.suspendComments(
                of: user.id, kind, hours: kind == "temporary" ? Int(hours) : nil, reason: reason
            )
        case .lift: try await api.liftCommentSuspension(of: user.id, reason: reason)
        case .review: try await api.requireCommentReview(of: user.id, !reviews, reason: reason)
        }
    }
}
