import SwiftUI

/// Whose smart playlists: the ones someone made, or the platform's scripts that admins run.
enum ScriptOwner: Sendable {
    case member, platform

    var path: String { self == .platform ? "admin/playlist-scripts" : "playlist-scripts" }
    var noun: String { self == .platform ? "script" : "smart playlist" }
    var title: String { self == .platform ? "Playlist automation" : "Smart playlists" }
}

struct ScriptStrategy: Identifiable, Sendable {
    let id: String
    let title: String
    let about: String

    static let all: [ScriptStrategy] = [
        .init(id: "standard", title: "Standard", about: "Clip query with sort and timeframe filters"),
        .init(id: "sleeper_hits", title: "Sleeper Hits", about: "Hidden gems, high retention but low view count"),
        .init(id: "viral_velocity", title: "Viral Velocity", about: "Fastest growing engagement in the last 48 hours"),
        .init(id: "community_favorites", title: "Community Favorites", about: "Highest save-to-view ratio among clips"),
        .init(id: "deep_cuts", title: "Deep Cuts", about: "High watch progress and good votes but under the radar"),
        .init(id: "fresh_faces", title: "Fresh Faces", about: "Best clips from new creators with 5 or fewer clips"),
        .init(id: "one_per_creator", title: "One per Creator", about: "One standout clip per creator for a broader mix"),
        .init(id: "diversity_roulette", title: "Across the Culture", about: "A creator-first mix spread across live-culture topics"),
        .init(id: "clip_of_the_day", title: "Clip of the Day", about: "The strongest current clip by momentum, views, and freshness"),
        .init(id: "weekend_mix", title: "Weekend Mix", about: "One clip per creator with a soft topic cap"),
        .init(id: "similar_vibes", title: "Similar Vibes", about: "Clips similar to a seed clip using AI embeddings"),
        .init(id: "cross_game_hits", title: "Cross-Category Hits", about: "Top clips across multiple specified Twitch categories"),
        .init(id: "controversial", title: "Controversial", about: "High comment density relative to views"),
        .init(id: "binge_worthy", title: "Binge-Worthy", about: "Clips from sessions where users watched 3 or more in a row"),
        .init(id: "rising_stars", title: "Rising Stars", about: "Creators whose recent performance beats their average"),
        .init(id: "twitch_top_game", title: "Twitch Top Category", about: "Import top Twitch clips for a specific category"),
        .init(id: "twitch_top_broadcaster", title: "Twitch Top Creator", about: "Import top Twitch clips for a specific creator channel"),
        .init(id: "twitch_trending", title: "Twitch Trending", about: "Trending clips from Twitch's current top categories"),
        .init(id: "twitch_discovery", title: "Twitch Discovery", about: "Clips from beyond Twitch's main categories (rank 11 to 20)"),
    ]

    static func title(of id: String) -> String { all.first { $0.id == id }?.title ?? id }
}

/// What admins can set beyond everyone else.
struct ScriptFilters: Encodable, Equatable, Sendable {
    var strategy = "standard"
    var gameId = ""
    var gameIds: [String] = []
    var broadcasterId = ""
    var tag = ""
    var excludeTags: [String] = []
    var language = ""
    var minVoteScore: Int?
    var minViewCount: Int?
    var excludeNsfw = true
    var top10KStreamers = false
    var seedClipId: UUID?

    private enum CodingKeys: String, CodingKey {
        case strategy, gameId, gameIds, broadcasterId, tag, excludeTags, language, minVoteScore, minViewCount
        case excludeNsfw, seedClipId
        case top10KStreamers = "top_10k_streamers"
    }

    /// An empty text is left out: the API would keep it and then match no clips. An empty list clears one.
    func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(strategy, forKey: .strategy)
        try values.encodeIfPresent(gameId.trimmed.nonEmpty, forKey: .gameId)
        try values.encode(gameIds, forKey: .gameIds)
        try values.encodeIfPresent(broadcasterId.trimmed.nonEmpty, forKey: .broadcasterId)
        try values.encodeIfPresent(tag.trimmed.nonEmpty, forKey: .tag)
        try values.encode(excludeTags, forKey: .excludeTags)
        try values.encodeIfPresent(language.trimmed.nonEmpty, forKey: .language)
        try values.encodeIfPresent(minVoteScore, forKey: .minVoteScore)
        try values.encodeIfPresent(minViewCount, forKey: .minViewCount)
        try values.encode(excludeNsfw, forKey: .excludeNsfw)
        try values.encode(top10KStreamers, forKey: .top10KStreamers)
        try values.encodeIfPresent(seedClipId, forKey: .seedClipId)
    }
}

/// The rules everyone has, with an admin's filters beside them.
struct ScriptBody: Encodable, Sendable {
    let rules: SmartPlaylistRules
    var filters: ScriptFilters?

    func encode(to encoder: any Encoder) throws {
        try rules.encode(to: encoder)
        try filters?.encode(to: encoder)
    }
}

/// The admin's part of the smart playlist form.
struct ScriptFilterFields: View {
    @Binding var filters: ScriptFilters
    let isNew: Bool
    @Environment(Session.self) private var session
    @State private var isChoosingSeed = false
    @State private var seedTitle: String?

    var body: some View {
        Section {
            switch filters.strategy {
            case "similar_vibes":
                Button(filters.seedClipId == nil ? "Choose seed clip" : "Change seed clip") { isChoosingSeed = true }
                if filters.seedClipId != nil { Text(seedTitle ?? "A seed clip is set.").font(Theme.body) }
            case "cross_game_hits": list("Twitch category IDs, comma separated", $filters.gameIds)
            case "twitch_top_game": FormField("Twitch category ID", text: $filters.gameId, limit: 50)
            case "twitch_top_broadcaster": FormField("Creator channel ID", text: $filters.broadcasterId, limit: 50)
            default: EmptyView()
            }
            FormField("Tag (optional)", text: $filters.tag, limit: 100)
            list("Excluded tags, comma separated", $filters.excludeTags)
            FormField("Language code (optional)", text: $filters.language, limit: 10)
            number("Minimum vote score", $filters.minVoteScore)
            number("Minimum views", $filters.minViewCount)
            Toggle("Leave out mature clips", isOn: $filters.excludeNsfw)
            Toggle("Top 10K creators only", isOn: $filters.top10KStreamers)
        } header: {
            Text("Filters")
        } footer: {
            if !isNew {
                FormNote("A saved tag, language, ID or minimum can be changed but not emptied. To drop one, make a new script.")
            }
        }
        .sheet(isPresented: $isChoosingSeed) {
            ClipPicker(heading: "Choose seed clip", api: session.api) { clip in
                filters.seedClipId = clip.id
                seedTitle = clip.title
            }
        }
    }

    private func list(_ title: String, _ values: Binding<[String]>) -> some View {
        ListField(title: title, values: values)
    }

    /// A field for a formatted value only takes it when typing ends, which tapping Save doesn't do.
    private func number(_ title: String, _ value: Binding<Int?>) -> some View {
        FormField(
            "\(title) (optional)",
            text: Binding { value.wrappedValue.map(String.init) ?? "" } set: { value.wrappedValue = Int($0) }, limit: 9
        )
        .keyboardType(.numberPad)
        .font(Theme.body)
    }
}

/// Words separated by commas. Keeps what was typed while it's being typed.
private struct ListField: View {
    let title: String
    @Binding var values: [String]
    @State private var text: String

    init(title: String, values: Binding<[String]>) {
        self.title = title
        _values = values
        _text = State(initialValue: values.wrappedValue.joined(separator: ", "))
    }

    var body: some View {
        FormField(title, text: $text, limit: 500)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .onChange(of: text) {
                values = text.split(separator: ",").map { String($0).trimmed }.filter { !$0.isEmpty }
            }
    }
}
