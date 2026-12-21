import SwiftUI

struct ClipDetailView: View {
    @State private var clip: Clip
    @State private var isRemoved = false
    @State private var isPlaying = false
    @State private var playerFailed = false
    @State private var hidesBar = false
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    private let refresh: @Sendable () async throws -> Clip

    /// Shows `clip` at once, then checks that it is still available.
    init(clip: Clip, refresh: @escaping @Sendable () async throws -> Clip) {
        _clip = State(initialValue: clip)
        self.refresh = refresh
    }

    var body: some View {
        Group {
            if isRemoved {
                ContentUnavailableView {
                    Text("Clip unavailable").font(Theme.title)
                } description: {
                    Text("It was removed or is no longer public.").font(Theme.body)
                }
            } else {
                content
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
        .navigationTitle(clip.broadcasterName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(hidesBar && !isRemoved ? .hidden : .automatic, for: .navigationBar)
        .onGeometryChange(for: Bool.self) { $0.size.width > $0.size.height } action: { hidesBar = $0 }
        .toolbar(.hidden, for: .tabBar)
        // Another tab can cover this screen without closing it.
        .onDisappear { isPlaying = false }
        .task {
            do {
                clip = try await refresh()
            } catch APIError.server(status: 404, _) {
                isRemoved = true
            } catch {
                // The feed's copy is still good enough to show and play.
            }
        }
    }

    /// The player sits above the scrolling details, so nothing can slide over it.
    /// In landscape a back button beside the player replaces the navigation bar,
    /// which would leave less than Twitch's minimum height on small phones.
    private var content: some View {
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
                    VStack(spacing: 0) { poster(canPlay: playerSize != nil) }
                        .frame(maxWidth: .infinity, maxHeight: isLandscape ? .infinity : nil)
                }
                if !isLandscape { details }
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

    @ViewBuilder private func poster(canPlay: Bool) -> some View {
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

    private var details: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(clip.title)
                    .font(Theme.title)
                    .foregroundStyle(Theme.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text([clip.broadcasterName, clip.gameName].compactMap(\.self).joined(separator: " · "))
                    .font(Theme.body)
                    .foregroundStyle(Theme.textSecondary)
                Text("\(clip.viewsText) · \(clip.createdAt, format: .relative(presentation: .named))")
                    .font(Theme.data)
                    .foregroundStyle(Theme.textTertiary)
                Text("Clipped by \(clip.creatorName)")
                    .font(Theme.data)
                    .foregroundStyle(Theme.textTertiary)
                Link(destination: clip.twitchClipUrl) {
                    Text("Watch on Twitch")
                        .font(Theme.title)
                        .foregroundStyle(Theme.link)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .border(Theme.link)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func notice(_ text: String) -> some View {
        Text(text)
            .font(Theme.body)
            .foregroundStyle(Theme.warning)
            .padding([.horizontal, .top], 16)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
