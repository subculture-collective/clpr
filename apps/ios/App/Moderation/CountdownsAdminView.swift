import SwiftUI

enum ExclusionReason: String, Codable, CaseIterable, Sendable {
    case request, dmca, takedown

    var title: String { self == .dmca ? "DMCA" : rawValue.capitalized }
}

/// A creator or one clip that countdowns leave out.
struct CountdownExclusion: Decodable, Identifiable, Sendable {
    let id: UUID
    let broadcasterId: String?
    let clipId: UUID?
    let reason: ExclusionReason
    let source: String
    let note: String?
    let createdAt: Date

    var title: String { broadcasterId.map { "Broadcaster \($0)" } ?? "Clip \(clipId?.path ?? "")" }

    var detail: String {
        [reason.title, source == "self_service" ? "by the broadcaster" : "by an admin", createdAt.formatted(date: .abbreviated, time: .omitted), note?.nonEmpty]
            .compactMap(\.self).joined(separator: " · ")
    }
}

/// An uploaded video that still shows an excluded clip.
struct CountdownRemoval: Decodable, Identifiable, Sendable {
    let renderId: String
    let kind: String
    let youtubeVideoId: String
    let editionDate: String
    let seriesSlug: String
    let clipId: UUID
    let clipTitle: String
    let broadcasterName: String
    let exclusionReason: ExclusionReason
    let exclusionSource: String
    let excludedAt: Date
    let dueAt: Date

    var id: String { "\(renderId)-\(clipId)" }
    var studio: URL? { URL(string: "https://studio.youtube.com/video/\(youtubeVideoId)/edit") }

    var due: String {
        "\(dueAt < .now ? "Overdue since" : "Due") \(dueAt.formatted(date: .abbreviated, time: .omitted))"
    }

    var detail: String {
        let what = "In the \(kind == "short" ? "Short" : "countdown") of \(seriesSlug), \(editionDate)."
        let who = exclusionSource == "self_service" ? "by the broadcaster" : "by an admin"
        return "\(what) Excluded (\(exclusionReason.title), \(who)) on \(excludedAt.formatted(date: .abbreviated, time: .omitted))."
    }
}

enum RemovalResolution: String, CaseIterable, Sendable {
    case edited, removed, kept

    var title: String {
        switch self {
        case .edited: "Clip cut from the video"
        case .removed: "Video removed"
        case .kept: "Kept (note why)"
        }
    }
}

extension APIClient {
    func countdownRemovals() async throws -> [CountdownRemoval] {
        let found: Envelope<[CountdownRemoval]?> = try await get("admin/countdowns/removals")
        return found.data ?? []
    }

    func countdownExclusions() async throws -> [CountdownExclusion] {
        let found: Envelope<[CountdownExclusion]?> = try await get("admin/countdowns/exclusions")
        return found.data ?? []
    }

    func exclude(clip: UUID?, broadcaster: String?, _ reason: ExclusionReason, note: String) async throws {
        var body = ["reason": reason.rawValue]
        body["clip_id"] = clip?.path
        body["broadcaster_id"] = broadcaster
        body["note"] = note.nonEmpty
        try await send(.post, "admin/countdowns/exclusions", body: body)
    }

    func resolve(_ removal: CountdownRemoval, _ resolution: RemovalResolution, note: String) async throws {
        var body = [
            "render_id": removal.renderId, "clip_id": removal.clipId.path, "resolution": resolution.rawValue,
        ]
        body["note"] = note.nonEmpty
        try await send(.post, "admin/countdowns/removals", body: body)
    }
}

private struct Countdowns: Sendable {
    let removals: [CountdownRemoval]
    let exclusions: [CountdownExclusion]
}

struct CountdownsAdminView: View {
    let api: APIClient
    @Environment(Session.self) private var session
    @State private var isExcluding = false
    @State private var resolving: CountdownRemoval?
    @State private var confirmation: Confirmation?

    var body: some View {
        Loaded("countdown controls", version: session.moderationVersion, load: { [api] in
            try await Countdowns(removals: api.countdownRemovals(), exclusions: api.countdownExclusions())
        }) { $found in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Broadcasters and clips left out of countdowns, and the uploaded videos that still show them.")
                        .foregroundStyle(Theme.textSecondary)
                    heading("Videos to fix")
                    if found.removals.isEmpty {
                        Text("No uploaded video shows an excluded clip.").foregroundStyle(Theme.textSecondary)
                    }
                    ForEach(found.removals) { removal(of: $0) }
                    heading("Left out")
                    if found.exclusions.isEmpty { Text("Nothing is excluded.").foregroundStyle(Theme.textSecondary) }
                    ForEach(found.exclusions) { exclusion($0) }
                }
                .font(Theme.body)
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .navigationTitle("Countdowns")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Exclude", systemImage: "plus") { isExcluding = true } }
        .sheet(isPresented: $isExcluding) { ExclusionForm(api: api) }
        .sheet(item: $resolving) { ResolutionForm(api: api, removal: $0) }
        .confirms($confirmation)
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .font(Theme.title)
            .foregroundStyle(Theme.textPrimary)
            .padding(.top, 12)
            .accessibilityAddTraits(.isHeader)
    }

    private func removal(of removal: CountdownRemoval) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(removal.clipTitle) · \(removal.broadcasterName)").font(Theme.title).foregroundStyle(Theme.textPrimary)
                Text(removal.due).font(Theme.data).foregroundStyle(Theme.textTertiary)
                Text(removal.detail).foregroundStyle(Theme.textSecondary)
            }
            .accessibilityElement(children: .combine)
            ButtonRow {
                if let studio = removal.studio {
                    Link("Open in YouTube Studio", destination: studio).buttonStyle(.secondary)
                }
                Button("Mark done") { resolving = removal }.buttonStyle(.primary)
            }
        }
        .padding(.bottom, 8)
    }

    private func exclusion(_ exclusion: CountdownExclusion) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(exclusion.title).font(Theme.title).foregroundStyle(Theme.textPrimary)
                Text(exclusion.detail).foregroundStyle(Theme.textSecondary)
            }
            .accessibilityElement(children: .combine)
            ButtonRow {
                if let clip = exclusion.clipId {
                    NavigationLink("Open clip", value: ModerationRoute.clip(clip)).buttonStyle(.secondary)
                }
                Button("Lift") { confirmLift(exclusion) }
                    .buttonStyle(.secondary)
                    .accessibilityLabel("Lift \(exclusion.title)")
            }
        }
        .padding(.bottom, 8)
    }

    private func confirmLift(_ exclusion: CountdownExclusion) {
        confirmation = Confirmation(
            title: "Lift this exclusion?", message: "\(exclusion.title) can appear in countdowns again.",
            button: "Lift", failure: "Couldn't lift the exclusion."
        ) {
            try await api.send(.delete, "admin/countdowns/exclusions/\(exclusion.id.path)")
            session.show("Exclusion lifted.")
        }
    }
}

private struct ExclusionForm: View {
    private enum Target: String, CaseIterable {
        case broadcaster = "Broadcaster"
        case clip = "One clip"
    }

    let api: APIClient
    @Environment(Session.self) private var session
    @State private var target = Target.broadcaster
    @State private var broadcaster = ""
    @State private var clip: Clip?
    @State private var reason = ExclusionReason.request
    @State private var note = ""
    @State private var isChoosing = false

    var body: some View {
        NavigationStack {
            FormSheet(
                heading: "Leave out", action: "Exclude", failure: "Couldn't exclude it.",
                isComplete: target == .clip ? clip != nil : !broadcaster.trimmed.isEmpty,
                save: {
                    try await api.exclude(
                        clip: target == .clip ? clip?.id : nil,
                        broadcaster: target == .broadcaster ? broadcaster.trimmed : nil, reason, note: note.trimmed
                    )
                    session.show("Excluded from countdowns.")
                    session.moderationVersion += 1
                },
                explain: { $0.complaint }
            ) {
                Section {
                    Picker("What", selection: $target) { ForEach(Target.allCases, id: \.self) { Text($0.rawValue) } }
                    if target == .broadcaster {
                        FormField("Twitch broadcaster ID", text: $broadcaster, limit: 50)
                    } else {
                        Button(clip == nil ? "Choose clip" : "Change clip") { isChoosing = true }
                        if let clip { Text(clip.title).font(Theme.body) }
                    }
                    Picker("Reason", selection: $reason) { ForEach(ExclusionReason.allCases, id: \.self) { Text($0.title) } }
                    FormField("Note (optional)", text: $note, limit: 500, isLong: true)
                }
            }
            .sheet(isPresented: $isChoosing) {
                ClipPicker(heading: "Choose clip", api: api) { clip = $0 }
            }
        }
    }
}

private struct ResolutionForm: View {
    let api: APIClient
    let removal: CountdownRemoval
    @Environment(Session.self) private var session
    @State private var resolution = RemovalResolution.edited
    @State private var note = ""

    var body: some View {
        NavigationStack {
            FormSheet(
                heading: "Mark done", action: "Done", failure: "Couldn't mark it done.",
                isComplete: resolution != .kept || !note.trimmed.isEmpty,
                save: {
                    try await api.resolve(removal, resolution, note: note.trimmed)
                    session.show("Marked done.")
                    session.moderationVersion += 1
                },
                explain: { session.staleMessage($0) ?? $0.complaint }
            ) {
                Section {
                    Text(removal.clipTitle).font(Theme.title)
                    Picker("What happened", selection: $resolution) {
                        ForEach(RemovalResolution.allCases, id: \.self) { Text($0.title) }
                    }
                    FormField("Note", text: $note, limit: 500, isLong: true)
                } footer: {
                    FormNote("It leaves this list for good.")
                }
            }
        }
    }
}
