import SwiftUI

struct ClipDetailView: View {
    @State private var clip: Clip?
    @State private var topics: [ClipTopic] = []
    @State private var error: APIError?
    @State private var attempt = 0
    @State private var isRemoved = false
    @State private var isPlaying = false
    @State private var playerFailed = false
    @State private var hidesBar = false
    @State private var report: ReportTarget?
    @Environment(Session.self) private var session
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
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
                content(clip)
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
        .toolbar(hidesBar && !isRemoved && clip != nil ? .hidden : .automatic, for: .navigationBar)
        .onGeometryChange(for: Bool.self) { $0.size.width > $0.size.height } action: { hidesBar = $0 }
        .toolbar(.hidden, for: .tabBar)
        // Another tab can cover this screen without closing it.
        .onDisappear { isPlaying = false }
        .task(id: attempt) {
            error = nil
            do {
                clip = try await api.clip(id: id)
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
            // Topics are extra; the clip is complete without them.
            if let found = try? await api.topics(ofClip: id) { topics = found }
        }
    }

    /// The player sits above the scrolling details, so nothing can slide over it.
    /// In landscape a back button beside the player replaces the navigation bar,
    /// which would leave less than Twitch's minimum height on small phones.
    private func content(_ clip: Clip) -> some View {
        GeometryReader { area in
            // Read here, not from state: a stale value could drop the player mid-rotation.
            let isLandscape = area.size.width > area.size.height
            let backWidth: CGFloat = isLandscape ? 56 : 0
            let playerSize = TwitchPlayer.size(
                fitting: CGSize(width: area.size.width - backWidth, height: area.size.height)
            )
            let layout = isLandscape
                ? AnyLayout(HStackLayout(alignment: .top, spacing: 0))
                : AnyLayout(VStackLayout(spacing: 0))
            layout {
                if isLandscape { backButton.frame(width: backWidth) }
                if isPlaying, !playerFailed, let playerSize {
                    TwitchPlayer(clipID: clip.twitchClipId, onFailure: { playerFailed = true }, openURL: { openURL($0) })
                        .frame(width: playerSize.width, height: playerSize.height)
                } else {
                    VStack(spacing: 0) { poster(clip, canPlay: playerSize != nil) }
                        .frame(maxWidth: .infinity, maxHeight: isLandscape ? .infinity : nil)
                }
                if !isLandscape { details(clip) }
            }
        }
    }

    private var backButton: some View {
        Button("Back", systemImage: "chevron.left") { dismiss() }
            .labelStyle(.iconOnly)
            .font(.title3)
            .frame(width: 44, height: 44)
            .contentShape(.rect)
    }

    @ViewBuilder private func poster(_ clip: Clip, canPlay: Bool) -> some View {
        if canPlay {
            Button {
                playerFailed = false
                isPlaying = true
            } label: {
                ClipThumbnail(clip: clip)
                    .overlay {
                        Image(systemName: "play.fill")
                            .font(.title)
                            .foregroundStyle(Theme.background)
                            .frame(width: 64, height: 64)
                            .background(Theme.action)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Play clip")
        } else {
            ClipThumbnail(clip: clip).accessibilityHidden(true)
        }
        if playerFailed {
            notice("The Twitch player didn't load. Check your connection and try again.")
        } else if !canPlay {
            notice("Turn your phone sideways to play this clip here.")
        }
    }

    private func details(_ clip: Clip) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(clip.title)
                    .font(Theme.title)
                    .foregroundStyle(Theme.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text("\(clip.viewsText) · \(clip.createdAt, format: .relative(presentation: .named))")
                    .font(Theme.data)
                    .foregroundStyle(Theme.textTertiary)
                Text("Clipped by \(clip.creatorName)")
                    .font(Theme.data)
                    .foregroundStyle(Theme.textTertiary)
                NavigationLink(value: CommentsRoute(clipID: clip.id)) {
                    Text(clip.commentCount.map { $0 == 0 ? "Comments" : "Comments (\($0))" } ?? "Comments")
                }
                .buttonStyle(.secondary)
                Link(destination: clip.twitchClipUrl) {
                    Text("Watch on Twitch")
                        .font(Theme.title)
                        .foregroundStyle(Theme.link)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .border(Theme.link)
                }
                collections(clip)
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

    private func notice(_ text: String) -> some View {
        Text(text)
            .font(Theme.body)
            .foregroundStyle(Theme.warning)
            .padding([.horizontal, .top], 16)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
