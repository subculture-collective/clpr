import SwiftUI

/// Rules that make a new playlist whenever they run.
struct SmartPlaylist: Decodable, Identifiable, Hashable, Sendable {
    enum Sort: String, Codable, CaseIterable, Sendable {
        case top, trending, hot, popular, new, rising, discussed

        var title: String { self == .discussed ? "Most discussed" : rawValue.capitalized }
    }

    enum Timeframe: String, Codable, CaseIterable, Sendable {
        case hour, day, week, month, year

        var title: String { "The last \(rawValue)" }
    }

    enum Schedule: String, Codable, CaseIterable, Sendable {
        case manual, hourly, daily, weekly, monthly

        /// The API refuses the others from most people.
        static let offered = [manual, daily, weekly]

        var title: String {
            switch self {
            case .manual: "Only when you ask"
            case .hourly: "Every hour"
            case .daily: "Every day"
            case .weekly: "Every week"
            case .monthly: "Every month"
            }
        }
    }

    let id: UUID
    let name: String
    let description: String?
    let sort: Sort
    let timeframe: Timeframe?
    let clipLimit: Int
    let visibility: PlaylistVisibility
    let isActive: Bool
    let schedule: Schedule
    let retentionDays: Int
    let titleTemplate: String?
    let lastRunAt: Date?
    let lastGeneratedPlaylistId: UUID?
    // Only admins' scripts use the ones below.
    let strategy: String?
    let gameId: String?
    let gameIds: [String]?
    let broadcasterId: String?
    let tag: String?
    let excludeTags: [String]?
    let language: String?
    let minVoteScore: Int?
    let minViewCount: Int?
    let excludeNsfw: Bool?
    let top10KStreamers: Bool?
    let seedClipId: UUID?

    var filters: ScriptFilters {
        ScriptFilters(
            strategy: strategy ?? "standard", gameId: gameId ?? "", gameIds: gameIds ?? [],
            broadcasterId: broadcasterId ?? "", tag: tag ?? "", excludeTags: excludeTags ?? [], language: language ?? "",
            minVoteScore: minVoteScore, minViewCount: minViewCount, excludeNsfw: excludeNsfw ?? true,
            top10KStreamers: top10KStreamers ?? false, seedClipId: seedClipId
        )
    }

    var rules: SmartPlaylistRules {
        SmartPlaylistRules(
            name: name, description: description ?? "", sort: sort, timeframe: timeframe ?? .week, clipLimit: clipLimit,
            visibility: visibility, isActive: isActive, schedule: schedule, retentionDays: retentionDays,
            titleTemplate: titleTemplate ?? ""
        )
    }

    /// "Top · the last week · 10 clips"
    var summary: String {
        [sort.title, timeframe?.title.lowercased(), clipLimit.counted("clip")].compactMap(\.self).joined(separator: " · ")
    }

    var timing: String { isActive ? schedule.title : "Paused" }
}

/// What someone fills in, sent as it is.
struct SmartPlaylistRules: Encodable, Sendable {
    var name = ""
    var description = ""
    var sort = SmartPlaylist.Sort.top
    var timeframe = SmartPlaylist.Timeframe.week
    var clipLimit = 20
    var visibility = PlaylistVisibility.private
    var isActive = true
    var schedule = SmartPlaylist.Schedule.weekly
    var retentionDays = 30
    var titleTemplate = ""

    var trimmed: SmartPlaylistRules {
        var rules = self
        rules.name = name.trimmed
        rules.description = description.trimmed
        rules.titleTemplate = titleTemplate.trimmed
        return rules
    }
}

struct SmartPlaylistsView: View {
    let api: APIClient
    var owner = ScriptOwner.member
    @Environment(Session.self) private var session
    @State private var isCreating = false
    @State private var opened: SmartPlaylist?

    var body: some View {
        PagedList(
            ListCopy(
                items: "\(owner.noun)s", emptyTitle: "No \(owner.noun)s yet",
                emptyAdvice: "Tap the plus button and choose what goes in. clpr then makes a new playlist every day or week."
            ),
            version: session.changes[.smart, default: 0],
            fetch: { [api, owner] (_: Int?) in Page(items: try await api.smartPlaylists(owner), next: nil) }
        ) { _, found in
            Button { opened = found } label: {
                LinkRow(title: found.name, detail: detail(of: found))
            }
            .buttonStyle(.plain)
        }
        .navigationTitle(owner.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("New \(owner.noun)", systemImage: "plus") { isCreating = true } }
        .sheet(isPresented: $isCreating) {
            SmartPlaylistForm(
                owner: owner, isNew: true, initial: SmartPlaylistRules(), filters: owner == .platform ? ScriptFilters() : nil
            ) { body in
                let made = try await api.createSmartPlaylist(body, owner)
                session.changed(.smart)
                opened = made
            }
        }
        .navigationDestination(item: $opened) { SmartPlaylistView(id: $0.id, name: $0.name, api: api, owner: owner) }
    }

    /// Admins' scripts say which strategy they follow.
    private func detail(of found: SmartPlaylist) -> String {
        let strategy = found.filters.strategy
        let what = owner == .platform && strategy != "standard"
            ? "\(ScriptStrategy.title(of: strategy)) · \(found.clipLimit.counted("clip"))" : found.summary
        return "\(what) · \(found.timing)"
    }
}

struct SmartPlaylistView: View {
    let id: UUID
    let name: String
    let api: APIClient
    var owner = ScriptOwner.member
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var isEditing = false
    @State private var asksToDelete = false
    @State private var asksToRun = false
    @State private var isWorking = false
    @State private var opened: ClipCollection?

    var body: some View {
        Loaded("\(owner.noun)s", version: session.changes[.smart, default: 0], load: { [api, id, owner] in
            try await api.smartPlaylist(id, owner)
        }) { $found in
            details(found)
                .navigationTitle(found.name)
                .toolbar {
                    Menu("More", systemImage: "ellipsis") {
                        Button("Edit", systemImage: "pencil") { isEditing = true }
                        Button("Delete \(owner.noun)", systemImage: "trash", role: .destructive) { asksToDelete = true }
                    }
                }
                .sheet(isPresented: $isEditing) {
                    SmartPlaylistForm(
                        owner: owner, isNew: false, initial: found.rules,
                        filters: owner == .platform ? found.filters : nil
                    ) { body in
                        try await api.updateSmartPlaylist(id, body, owner)
                        session.changed(.smart)
                    }
                }
                .confirmationDialog("Delete \(found.name)?", isPresented: $asksToDelete, titleVisibility: .visible) {
                    Button("Delete \(owner.noun)", role: .destructive) { delete() }
                } message: {
                    Text("The playlists it made stay until their time is up.")
                }
                .alert("Make a playlist now?", isPresented: $asksToRun) {
                    Button("Make playlist") { run() }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("This makes a new playlist from \(found.name) right now.")
                }
        }
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $opened) { ClipCollectionView(collection: $0, api: api) }
    }

    private func details(_ found: SmartPlaylist) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let description = found.description?.nonEmpty { Text(description).foregroundStyle(Theme.textPrimary) }
                if owner == .platform { fact("Strategy", ScriptStrategy.title(of: found.filters.strategy)) }
                let usesSort = owner == .member || found.filters.strategy == "standard"
                fact("Which clips", usesSort ? found.summary : found.clipLimit.counted("clip"))
                fact("New playlist", found.timing)
                fact("Who can see it", found.visibility.title)
                fact("Kept for", found.retentionDays.counted("day"))
                fact("Last made", found.lastRunAt?.formatted(date: .abbreviated, time: .omitted) ?? "Not yet")
                if let latest = found.lastGeneratedPlaylistId {
                    Button("Open the latest playlist") { open(latest, found.name) }.buttonStyle(.primary)
                }
                if found.isActive {
                    Button("Make a playlist now") { if owner == .platform { asksToRun = true } else { run() } }
                        .buttonStyle(.secondary)
                        .disabled(isWorking)
                } else {
                    Text("Edit it and turn it on to make playlists again.").foregroundStyle(Theme.textSecondary)
                }
            }
            .font(Theme.body)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func fact(_ name: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(Theme.data).foregroundStyle(Theme.textTertiary)
            Text(value).foregroundStyle(Theme.textSecondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func open(_ playlist: UUID, _ title: String) {
        opened = ClipCollection(title: title, source: .playlist(id: playlist))
    }

    private func run() {
        isWorking = true
        session.perform("make playlists", failure: "Couldn't make a playlist.") {
            defer { isWorking = false }
            do {
                let playlist = try await api.runSmartPlaylist(id, owner)
                session.changed(.smart)
                session.changed(.playlists)
                open(playlist.id, playlist.title)
            } catch APIError.server(status: 409, _, _) {
                session.show("No clips fit these rules right now.", isProblem: true)
            }
        }
    }

    private func delete() {
        session.perform("delete \(owner.noun)s", failure: "Couldn't delete the \(owner.noun).") {
            try await api.send(.delete, "\(owner.path)/\(id.path)")
            dismiss()
            session.changed(.smart)
            session.show("\(owner.noun.capitalizedFirst) deleted.")
        }
    }
}

private struct SmartPlaylistForm: View {
    let owner: ScriptOwner
    let isNew: Bool
    let initial: SmartPlaylistRules
    let save: @MainActor (ScriptBody) async throws -> Void
    @State private var rules: SmartPlaylistRules
    /// Nil for everyone but an admin working on the platform's scripts.
    @State private var filters: ScriptFilters?

    init(
        owner: ScriptOwner, isNew: Bool, initial: SmartPlaylistRules, filters: ScriptFilters?,
        save: @escaping @MainActor (ScriptBody) async throws -> Void
    ) {
        self.owner = owner
        self.isNew = isNew
        self.initial = initial
        self.save = save
        _rules = State(initialValue: initial)
        _filters = State(initialValue: filters)
    }

    var body: some View {
        NavigationStack {
            FormSheet(
                heading: isNew ? "New \(owner.noun)" : "Edit \(owner.noun)", action: isNew ? "Create" : "Save",
                failure: "Couldn't save the \(owner.noun).", isComplete: !rules.name.trimmed.isEmpty,
                save: { try await save(ScriptBody(rules: rules.trimmed, filters: filters)) },
                explain: { $0.complaint }
            ) {
                Section {
                    FormField("Name", text: $rules.name, limit: 100)
                    FormField("Description (optional)", text: $rules.description, limit: 500, isLong: true)
                }
                Section {
                    if let strategy = filters?.strategy {
                        choice("Strategy", Binding { strategy } set: { filters?.strategy = $0 }, ScriptStrategy.all.map(\.id)) {
                            ScriptStrategy.title(of: $0)
                        }
                    }
                    if (filters?.strategy ?? "standard") == "standard" {
                        choice("Which clips", $rules.sort, SmartPlaylist.Sort.allCases, name: \.title)
                        choice("From", $rules.timeframe, SmartPlaylist.Timeframe.allCases, name: \.title)
                    }
                    choice("How many", $rules.clipLimit, [10, 20, 30, 50, 100].including(initial.clipLimit)) { String($0) }
                } header: {
                    Text("What goes in")
                } footer: {
                    if let strategy = filters?.strategy, let found = ScriptStrategy.all.first(where: { $0.id == strategy }) {
                        FormNote(found.about)
                    }
                }
                if let current = filters {
                    ScriptFilterFields(filters: Binding { filters ?? current } set: { filters = $0 }, isNew: isNew)
                }
                Section {
                    choice(
                        "New playlist", $rules.schedule,
                        owner == .platform ? SmartPlaylist.Schedule.allCases : SmartPlaylist.Schedule.offered.including(initial.schedule),
                        name: \.title
                    )
                    choice("Keep each for", $rules.retentionDays, [7, 30, 90, 365].including(initial.retentionDays)) { $0.counted("day") }
                    Toggle("Turned on", isOn: $rules.isActive)
                } header: {
                    Text("When")
                } footer: {
                    FormNote("While it's off, it makes no playlists.")
                }
                Section {
                    FormField("Playlist title (optional)", text: $rules.titleTemplate, limit: 200)
                } footer: {
                    FormNote("Without one, playlists are called \"Name • Date\". You can use {name}, {date}, {day}, {week_start} and {month}.")
                }
                Section {
                    choice("Who can see it", $rules.visibility, PlaylistVisibility.allCases, name: \.title)
                } footer: {
                    FormNote(rules.visibility.explanation)
                }
            }
        }
    }

    private func choice<Choice: Hashable>(
        _ title: String, _ chosen: Binding<Choice>, _ choices: [Choice], name: @escaping (Choice) -> String
    ) -> some View {
        Picker(title, selection: chosen) {
            ForEach(choices, id: \.self) { Text(name($0)) }
        }
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

private extension Array where Element: Equatable {
    /// Keeps a value that was set elsewhere among the choices.
    func including(_ current: Element) -> [Element] { contains(current) ? self : self + [current] }
}

extension APIClient {
    func smartPlaylists(_ owner: ScriptOwner = .member) async throws -> [SmartPlaylist] {
        let found: Envelope<[SmartPlaylist]?> = try await get(owner.path)
        return found.data ?? []
    }

    /// The API only has the list.
    func smartPlaylist(_ id: UUID, _ owner: ScriptOwner = .member) async throws -> SmartPlaylist {
        guard let found = try await smartPlaylists(owner).first(where: { $0.id == id }) else {
            throw APIError.server(status: 404, message: nil, code: nil)
        }
        return found
    }

    func createSmartPlaylist(_ body: any Encodable & Sendable, _ owner: ScriptOwner = .member) async throws -> SmartPlaylist {
        let made: Envelope<SmartPlaylist> = try await send(.post, owner.path, body: body)
        return made.data
    }

    func updateSmartPlaylist(_ id: UUID, _ body: any Encodable & Sendable, _ owner: ScriptOwner = .member) async throws {
        try await send(.put, "\(owner.path)/\(id.path)", body: body)
    }

    /// Makes a playlist from the rules now.
    func runSmartPlaylist(_ id: UUID, _ owner: ScriptOwner = .member) async throws -> SavedPlaylist {
        let made: Envelope<SavedPlaylist> = try await send(.post, "\(owner.path)/\(id.path)/generate")
        return made.data
    }
}
