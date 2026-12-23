import SwiftUI

struct ClipDetailView: View {
    @State private var clip: Clip?
    @State private var topics: [ClipTopic] = []
    @State private var placements: [CountdownFeature] = []
    @State private var error: APIError?
    @State private var attempt = 0
    @State private var isRemoved = false
    @State private var isPlaying = false
    @State private var report: ReportTarget?
    @Environment(Session.self) private var session
    @Environment(\.dynamicTypeSize) private var typeSize
    private let id: UUID
    private let api: APIClient

    /// Shows `clip` at once if there is one, then checks that it is still available.
    init(id: UUID, clip: Clip?, api: APIClient) {
        self.id = id
        self.api = api
        _clip = State(initialValue: clip)
    }

    var body: some View {
        Group {
            if isRemoved {
                ContentUnavailableView {
                    Text("Clip unavailable").font(Theme.title)
                } description: {
                    Text("It was removed or is no longer public.").font(Theme.body)
                }
            } else if let clip {
                ClipStage(clip: clip, isPlaying: $isPlaying) {} details: { details(clip) }
            } else if let error {
                ContentUnavailableView {
                    Text(error.title(for: "clips")).font(Theme.title)
                } description: {
                    Text(error.advice).font(Theme.body)
                } actions: {
                    RetryButton { attempt += 1 }
                }
            } else {
                ProgressView("Loading clip").font(Theme.body).foregroundStyle(Theme.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
        .navigationTitle(clip?.broadcasterName ?? "Clip")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .task(id: attempt) {
            error = nil
            do {
                let found = try await api.clip(id: id)
                session.read(found)
                clip = found
            } catch APIError.server(status: 404, _, _) {
                isRemoved = true
                return
            } catch is CancellationError {
                return
            } catch {
                // Shown only without a clip: the list's copy is still good enough to play.
                self.error = error as? APIError ?? .invalidResponse
                if clip == nil { return }
            }
            // Topics and countdown places are extra; the clip is complete without them.
            if let found = try? await api.topics(ofClip: id) { topics = found }
            if let found = try? await api.countdownFeatures(["clip_id": id.path]) { placements = found }
        }
    }

    private func details(_ clip: Clip) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(clip.title)
                    .font(Theme.title)
                    .foregroundStyle(Theme.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text(clip.statsText)
                    .font(Theme.data)
                    .foregroundStyle(Theme.textTertiary)
                clippedBy(clip)
                if let submitter = clip.submittedBy {
                    NavigationLink(value: UserRoute(username: submitter.username)) {
                        Text("Submitted by \(submitter.displayName)")
                            .font(Theme.body)
                            .foregroundStyle(Theme.link)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
                ClipActions(clip: Binding { self.clip ?? clip } set: { self.clip = $0 })
                NavigationLink(value: CommentsRoute(clipID: clip.id)) {
                    Text(clip.commentCount.map { $0 == 0 ? "Comments" : "Comments (\($0))" } ?? "Comments")
                }
                .buttonStyle(.secondary)
                if let origin = clip.origin, let page = clip.twitchClipUrl {
                    Link("Watch on \(origin)", destination: page).buttonStyle(.secondary)
                }
                CountdownFeatures(features: placements)
                if let source = clip.sourceMetadata?.archive { archiveSource(source) }
                collections(clip)
                ClipExtras(clipID: clip.id, api: api)
                Button {
                    session.perform("report this clip", failure: "Couldn't open the report.") {
                        report = ReportTarget(kind: .clip, id: clip.id)
                    }
                } label: {
                    Text("Report this clip")
                        .font(Theme.body)
                        .foregroundStyle(Theme.link)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .sheet(item: $report) { ReportSheet(target: $0) }
    }

    /// Leads to the other clips they made, when Twitch said who they are.
    @ViewBuilder private func clippedBy(_ clip: Clip) -> some View {
        if let id = clip.creatorId, !id.isEmpty, !clip.creatorName.isEmpty {
            NavigationLink(value: ClipCollection(title: clip.creatorName, source: .clippedBy(id: id))) {
                Text("Clipped by \(clip.creatorName)")
                    .font(Theme.body)
                    .foregroundStyle(Theme.link)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
        } else {
            Text("Clipped by \(clip.creatorName)")
                .font(Theme.data)
                .foregroundStyle(Theme.textTertiary)
        }
    }

    @ViewBuilder private func archiveSource(_ source: Clip.ArchiveSource) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            // The address is the submitter's, so only a secure one is opened.
            if source.passage.url.scheme == "https" {
                Link("Source: \(source.title)", destination: source.passage.url).barControl()
            } else {
                Text("Source: \(source.title)").font(Theme.body).foregroundStyle(Theme.textSecondary)
            }
            Text("Provenance declared by the archive, not verified by clpr.")
                .font(Theme.data)
                .foregroundStyle(Theme.textTertiary)
        }
    }

    @ViewBuilder private func collections(_ clip: Clip) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let id = clip.broadcasterId {
                collectionLink("Creator", .init(title: clip.broadcasterName, source: .creator(id: id)))
            }
            if let id = clip.gameId, let name = clip.gameName {
                collectionLink("Category", .init(title: name, source: .category(id: id)))
            }
            ForEach(topics) { collectionLink("Topic", $0.collection) }
        }
    }

    private func collectionLink(_ kind: String, _ collection: ClipCollection) -> some View {
        NavigationLink(value: collection) {
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
            layout {
                Text(kind).font(Theme.data).foregroundStyle(Theme.textTertiary)
                Text(collection.title).font(Theme.body).foregroundStyle(Theme.link)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}
