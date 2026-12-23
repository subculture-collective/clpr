import SwiftUI

/// A clip's player, or its picture until it plays. It sits above the scrolling `details`, so
/// nothing can slide over it. In landscape a back button and `rail` beside the player replace the
/// navigation bar, which would leave less than Twitch's minimum height on small phones.
struct ClipStage<Rail: View, Details: View>: View {
    let clip: Clip
    @Binding var isPlaying: Bool
    /// Off for something that isn't in clpr's library yet.
    var recordsHistory = true
    /// Says when the player appears and goes away, which also happens when the phone turns.
    var onPlayerChange: (Bool) -> Void = { _ in }
    /// Called when an uploaded clip has played to its end. Twitch's player doesn't say.
    var onEnd: () -> Void = {}
    @ViewBuilder let rail: Rail
    @ViewBuilder let details: Details
    @State private var playerFailed = false
    @State private var hidesBar = false
    @Environment(Session.self) private var session
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        GeometryReader { area in
            // Read here, not from state: a stale value could drop the player mid-rotation.
            let isLandscape = area.size.width > area.size.height
            let railWidth: CGFloat = isLandscape ? 56 : 0
            let room = CGSize(width: area.size.width - railWidth, height: area.size.height)
            let playerSize: CGSize? = switch clip.player {
            case .twitch: TwitchPlayer.size(fitting: room)
            case .video: CGSize(width: room.width, height: min(room.height, room.width * 9 / 16))
            case .elsewhere: nil
            }
            let layout = isLandscape
                ? AnyLayout(HStackLayout(alignment: .top, spacing: 0))
                : AnyLayout(VStackLayout(spacing: 0))
            layout {
                if isLandscape {
                    VStack(spacing: 0) {
                        Button("Back", systemImage: "chevron.left") { dismiss() }.buttonStyle(.icon)
                        rail
                    }
                    .frame(width: railWidth)
                }
                if isPlaying, !playerFailed, let playerSize {
                    ZStack {
                        switch clip.player {
                        case .twitch(let name):
                            TwitchPlayer(clipID: name, onFailure: { playerFailed = true }, openURL: { openURL($0) })
                                .id(clip.id)
                                .task { if recordsHistory { await session.recordWatching(clip) } }
                        case .video(let address):
                            UploadedPlayer(clip: clip, address: address, onFailure: { playerFailed = true }, onEnd: onEnd)
                                .id(clip.id)
                        case .elsewhere:
                            EmptyView()
                        }
                    }
                    .frame(width: playerSize.width, height: playerSize.height)
                    .onAppear { onPlayerChange(true) }
                    .onDisappear { onPlayerChange(false) }
                } else {
                    VStack(spacing: 0) { poster(canPlay: playerSize != nil) }
                        .frame(maxWidth: .infinity, maxHeight: isLandscape ? .infinity : nil)
                }
                if !isLandscape { details }
            }
        }
        .toolbar(hidesBar ? .hidden : .automatic, for: .navigationBar)
        .onGeometryChange(for: Bool.self) { $0.size.width > $0.size.height } action: { hidesBar = $0 }
        .onChange(of: clip.id) { playerFailed = false }
        // Another tab can cover this screen without closing it.
        .onDisappear { isPlaying = false }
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
            if case .video = clip.player {
                notice("This video didn't play. Check your connection and try again.")
            } else {
                notice("The Twitch player didn't load. Check your connection and try again.")
            }
        } else if clip.player == .elsewhere {
            notice(clip.origin.map { "This clip only plays on \($0)." } ?? "This video isn't ready yet.")
        } else if !canPlay {
            notice("Turn your phone sideways to play this clip here.")
        }
    }

    private func notice(_ text: String) -> some View {
        Text(text)
            .font(Theme.body)
            .foregroundStyle(Theme.warning)
            .fixedSize(horizontal: false, vertical: true)
            .padding([.horizontal, .top], 16)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
