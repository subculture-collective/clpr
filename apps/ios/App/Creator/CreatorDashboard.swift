import SwiftUI

/// A creator's clips, for the creator and for moderators. Creators also see their countdowns and clip packs.
struct CreatorDashboardView: View {
    private enum Part: String, CaseIterable {
        case clips, countdowns, packs

        var title: String {
            switch self {
            case .clips: "Clips"
            case .countdowns: "Countdowns"
            case .packs: "Clip packs"
            }
        }
    }

    let creatorID: String
    let api: APIClient
    @Environment(Session.self) private var session
    @State private var part = Part.clips
    @State private var model: PagedListModel<Clip, Int>
    @State private var renaming: Clip?

    init(creatorID: String, api: APIClient) {
        self.creatorID = creatorID
        self.api = api
        _model = State(initialValue: PagedListModel { try await api.creatorClips(creatorID, page: $0 ?? 1) })
    }

    var body: some View {
        Group {
            if session.account?.manages(creatorID) == true {
                dashboard
            } else {
                ContentUnavailableView {
                    Text("Not your dashboard").font(Theme.title)
                } description: {
                    Text("Only the creator and moderators can manage these clips.").font(Theme.body)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
        .navigationTitle("Creator dashboard")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var dashboard: some View {
        VStack(spacing: 0) {
            // Countdowns and clip packs belong to the person who is signed in.
            if session.account?.creatorID == creatorID {
                SegmentPicker(title: "Show", choice: $part, name: \.title)
            }
            switch part {
            case .clips: clips
            case .countdowns: MyCountdownsView(api: api)
            case .packs: ClipPacksView(api: api)
            }
        }
        .sheet(item: $renaming) { clip in
            NavigationStack {
                RenameClipForm(clip: clip, api: api) { title in
                    change(clip.id) { $0.title = title }
                    session.show("Title saved.")
                }
            }
        }
    }

    private var clips: some View {
        PagedList(
            ListCopy(items: "clips", emptyTitle: "No clips yet", emptyAdvice: "Clips made with this Twitch account show up here."),
            model: model
        ) { _, clip in
            HStack(alignment: .top, spacing: 0) {
                NavigationLink(value: clip) { row(clip) }.buttonStyle(.plain)
                menu(for: clip)
            }
        }
        .toolbar {
            // Analytics are found by the name stored on the clips.
            if let name = model.items.first?.creatorName {
                NavigationLink("Analytics", value: CreatorRoute.analytics(creatorName: name))
            }
        }
    }

    private func row(_ clip: Clip) -> some View {
        let hidden = clip.isHidden == true ? "Hidden" : nil
        return LinkRow(
            title: clip.title, detail: [hidden, clip.statsText].compactMap(\.self).joined(separator: " · "),
            image: .some(clip.picture)
        )
    }

    private func menu(for clip: Clip) -> some View {
        Menu {
            Button("Rename", systemImage: "pencil") { renaming = clip }
            if clip.isHidden == true {
                Button("Show clip", systemImage: "eye") { setHidden(clip, false) }
            } else {
                Button("Hide clip", systemImage: "eye.slash") { setHidden(clip, true) }
            }
        } label: {
            Image(systemName: "ellipsis")
                .foregroundStyle(Theme.link)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
        .padding(.top, 8)
        .padding(.trailing, 4)
        .accessibilityLabel("More for \(clip.title)")
    }

    private func setHidden(_ clip: Clip, _ hidden: Bool) {
        change(clip.id) { $0.isHidden = hidden }
        Task {
            do {
                try await api.setHidden(clip.id, hidden)
                session.show(hidden ? "Clip hidden." : "Clip is public again.")
            } catch {
                change(clip.id) { $0.isHidden = !hidden }
                let error = error as? APIError ?? .invalidResponse
                session.show(error.clipChangeRefusal(showing: !hidden) ?? "Couldn't update the clip. \(error.advice)", isProblem: true)
            }
        }
    }

    private func change(_ id: UUID, _ change: (inout Clip) -> Void) {
        model.update { clips in
            if let index = clips.firstIndex(where: { $0.id == id }) { change(&clips[index]) }
        }
    }
}

private struct RenameClipForm: View {
    let clip: Clip
    let api: APIClient
    let saved: (String) -> Void
    @State private var title: String

    init(clip: Clip, api: APIClient, saved: @escaping (String) -> Void) {
        self.clip = clip
        self.api = api
        self.saved = saved
        _title = State(initialValue: clip.title)
    }

    var body: some View {
        let trimmed = title.trimmed
        FormSheet(
            heading: "Rename clip", action: "Save", failure: "Couldn't save the title.", isComplete: !trimmed.isEmpty,
            save: {
                try await api.rename(clip.id, to: trimmed)
                saved(trimmed)
            },
            explain: { $0.clipChangeRefusal() }
        ) {
            Section {
                FormField("Title", text: $title, limit: 255, isLong: true)
            }
        }
    }
}

extension APIError {
    /// Why the API won't let a creator change a clip, when it is something to say.
    func clipChangeRefusal(showing: Bool = false) -> String? {
        switch self {
        case .rateLimited: "You're making changes too quickly. Wait a minute and try again."
        case .server(403, let message, _) where showing, .server(409, let message, _) where showing:
            message ?? "This clip can't be shown again."
        case .server(403, _, _): "You don't have permission to change this clip."
        case .server(409, let message, _): message ?? "This clip can't be changed right now."
        default: nil
        }
    }
}

extension APIClient {
    func creatorClips(_ creatorID: String, page: Int) async throws -> ClipPage {
        let found: ListEnvelope<Clip> = try await get(
            "creators/\(creatorID)/clips", query: ["page": String(page), "limit": "25"]
        )
        return found.page(page)
    }

    func rename(_ clip: UUID, to title: String) async throws {
        try await send(.put, "clips/\(clip.path)/metadata", body: ["title": title])
    }

    func setHidden(_ clip: UUID, _ hidden: Bool) async throws {
        try await send(.put, "clips/\(clip.path)/visibility", body: ["is_hidden": hidden])
    }
}
