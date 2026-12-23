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

    enum Schedule: String, Codable, Sendable {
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
    @Environment(Session.self) private var session
    @State private var isCreating = false
    @State private var opened: SmartPlaylist?

    var body: some View {
        PagedList(
            ListCopy(
                items: "smart playlists", emptyTitle: "No smart playlists yet",
                emptyAdvice: "Tap the plus button and choose what goes in. clpr then makes you a new playlist every day or week."
            ),
            version: session.changes[.smart, default: 0],
            fetch: { [api] (_: Int?) in Page(items: try await api.smartPlaylists(), next: nil) }
        ) { _, found in
            Button { opened = found } label: {
                LinkRow(title: found.name, detail: "\(found.summary) · \(found.timing)")
            }
            .buttonStyle(.plain)
        }
        .navigationTitle("Smart playlists")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("New smart playlist", systemImage: "plus") { isCreating = true } }
        .sheet(isPresented: $isCreating) {
            SmartPlaylistForm(heading: "New smart playlist", action: "Create", initial: SmartPlaylistRules()) { rules in
                let made = try await api.createSmartPlaylist(rules)
                session.changed(.smart)
                opened = made
            }
        }
        .navigationDestination(item: $opened) { SmartPlaylistView(id: $0.id, name: $0.name, api: api) }
    }
}

struct SmartPlaylistView: View {
    let id: UUID
    let name: String
    let api: APIClient
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var isEditing = false
    @State private var asksToDelete = false
    @State private var isWorking = false
    @State private var opened: ClipCollection?

    var body: some View {
        Loaded("smart playlists", version: session.changes[.smart, default: 0], load: { [api, id] in try await api.smartPlaylist(id) }) { $found in
            details(found)
                .navigationTitle(found.name)
                .toolbar {
                    Menu("More", systemImage: "ellipsis") {
                        Button("Edit", systemImage: "pencil") { isEditing = true }
                        Button("Delete smart playlist", systemImage: "trash", role: .destructive) { asksToDelete = true }
                    }
                }
                .sheet(isPresented: $isEditing) {
                    SmartPlaylistForm(heading: "Edit smart playlist", action: "Save", initial: found.rules) { rules in
                        try await api.updateSmartPlaylist(id, rules)
                        session.changed(.smart)
                    }
                }
                .confirmationDialog("Delete \(found.name)?", isPresented: $asksToDelete, titleVisibility: .visible) {
                    Button("Delete smart playlist", role: .destructive) { delete() }
                } message: {
                    Text("The playlists it made stay until their time is up.")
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
                fact("Which clips", found.summary)
                fact("New playlist", found.timing)
                fact("Who can see it", found.visibility.title)
                fact("Kept for", found.retentionDays.counted("day"))
                fact("Last made", found.lastRunAt?.formatted(date: .abbreviated, time: .omitted) ?? "Not yet")
                if let latest = found.lastGeneratedPlaylistId {
                    Button("Open the latest playlist") { open(latest, found.name) }.buttonStyle(.primary)
                }
                if found.isActive {
                    Button("Make a playlist now") { run() }.buttonStyle(.secondary).disabled(isWorking)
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
                let playlist = try await api.runSmartPlaylist(id)
                session.changed(.smart)
                session.changed(.playlists)
                open(playlist.id, playlist.title)
            } catch APIError.server(status: 409, _, _) {
                session.show("No clips fit these rules right now.", isProblem: true)
            }
        }
    }

    private func delete() {
        session.perform("delete smart playlists", failure: "Couldn't delete the smart playlist.") {
            try await api.send(.delete, "playlist-scripts/\(id.path)")
            dismiss()
            session.changed(.smart)
            session.show("Smart playlist deleted.")
        }
    }
}

private struct SmartPlaylistForm: View {
    let heading: String
    let action: String
    let initial: SmartPlaylistRules
    let save: @MainActor (SmartPlaylistRules) async throws -> Void
    @State private var rules: SmartPlaylistRules

    init(
        heading: String, action: String, initial: SmartPlaylistRules,
        save: @escaping @MainActor (SmartPlaylistRules) async throws -> Void
    ) {
        self.heading = heading
        self.action = action
        self.initial = initial
        self.save = save
        _rules = State(initialValue: initial)
    }

    var body: some View {
        NavigationStack {
            FormSheet(
                heading: heading, action: action, failure: "Couldn't save the smart playlist.",
                isComplete: !rules.name.trimmed.isEmpty, save: { try await save(rules.trimmed) }
            ) {
                Section {
                    FormField("Name", text: $rules.name, limit: 100)
                    FormField("Description (optional)", text: $rules.description, limit: 500, isLong: true)
                }
                Section("What goes in") {
                    choice("Which clips", $rules.sort, SmartPlaylist.Sort.allCases, name: \.title)
                    choice("From", $rules.timeframe, SmartPlaylist.Timeframe.allCases, name: \.title)
                    choice("How many", $rules.clipLimit, [10, 20, 30, 50, 100].including(initial.clipLimit)) { String($0) }
                }
                Section {
                    choice("New playlist", $rules.schedule, SmartPlaylist.Schedule.offered.including(initial.schedule), name: \.title)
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

private extension Array where Element: Equatable {
    /// Keeps a value that was set elsewhere among the choices.
    func including(_ current: Element) -> [Element] { contains(current) ? self : self + [current] }
}

extension APIClient {
    func smartPlaylists() async throws -> [SmartPlaylist] {
        let found: Envelope<[SmartPlaylist]?> = try await get("playlist-scripts")
        return found.data ?? []
    }

    /// The API only has the list.
    func smartPlaylist(_ id: UUID) async throws -> SmartPlaylist {
        guard let found = try await smartPlaylists().first(where: { $0.id == id }) else {
            throw APIError.server(status: 404, message: nil, code: nil)
        }
        return found
    }

    func createSmartPlaylist(_ rules: SmartPlaylistRules) async throws -> SmartPlaylist {
        let made: Envelope<SmartPlaylist> = try await send(.post, "playlist-scripts", body: rules)
        return made.data
    }

    func updateSmartPlaylist(_ id: UUID, _ rules: SmartPlaylistRules) async throws {
        try await send(.put, "playlist-scripts/\(id.path)", body: rules)
    }

    /// Makes a playlist from the rules now.
    func runSmartPlaylist(_ id: UUID) async throws -> SavedPlaylist {
        let made: Envelope<SavedPlaylist> = try await send(.post, "playlist-scripts/\(id.path)/generate")
        return made.data
    }
}
