import AVKit
import SwiftUI

/// Plays a clip that was uploaded to clpr. Unlike Twitch's player it has no smallest size,
/// goes on where the person stopped, and shows the clip's captions.
struct UploadedPlayer: View {
    let clip: Clip
    let address: URL
    let onFailure: () -> Void
    let onEnd: () -> Void
    @State private var player = AVPlayer()
    @State private var captions: [Caption] = []
    @State private var time = 0.0
    @Environment(Session.self) private var session

    var body: some View {
        VideoPlayer(player: player) {
            if let caption = captions.last(where: { $0.span.contains(time) }) {
                Text(caption.text)
                    .font(Theme.body)
                    .foregroundStyle(Theme.textPrimary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.black.opacity(0.8))
                    .padding(.bottom, 8)
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
        .task { captions = (try? await session.api.captions(ofClip: clip.id)) ?? [] }
        .task { await play() }
        .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification)) {
            guard $0.object as? AVPlayerItem === player.currentItem else { return }
            time = length
            onEnd()
        }
    }

    private var length: Double {
        let known = player.currentItem?.duration.seconds ?? 0
        return known.isFinite && known > 0 ? known : clip.length ?? 0
    }

    /// Runs until the player goes away.
    private func play() async {
        let start = await session.placeToResume(clip)
        guard !Task.isCancelled else { return }
        // Sound plays with the ringer off, as it does in Twitch's player.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        let item = AVPlayerItem(url: URL(string: address.relativeString, relativeTo: session.api.baseURL) ?? address)
        player.replaceCurrentItem(with: item)
        if start > 0 { await player.seek(to: CMTime(seconds: start, preferredTimescale: 600)) }
        player.play()
        var recorded = ContinuousClock.now
        while (try? await Task.sleep(for: .milliseconds(250))) != nil {
            if item.status == .failed { return onFailure() }
            time = player.currentTime().seconds
            if ContinuousClock.now - recorded > .seconds(30), player.rate > 0 {
                recorded = .now
                session.recordPlace(clip, at: time, of: length)
            }
        }
        player.pause()
        session.recordPlace(clip, at: time, of: length)
    }
}

struct Caption: Equatable, Sendable {
    let span: Range<Double>
    let text: String

    /// Reads WebVTT as the API writes it: a number, the times and the text of each caption.
    static func list(webVTT text: String) -> [Caption] {
        text.replacing("\r\n", with: "\n").split(separator: "\n\n").compactMap { block in
            let lines = block.split(separator: "\n")
            guard let index = lines.firstIndex(where: { $0.contains("-->") }) else { return nil }
            let times = lines[index].split(separator: "-->").compactMap(seconds)
            let words = lines[(index + 1)...].joined(separator: "\n")
                .replacing("&lt;", with: "<").replacing("&gt;", with: ">").replacing("&amp;", with: "&")
            guard times.count == 2, times[0] < times[1], !words.isEmpty else { return nil }
            return Caption(span: times[0]..<times[1], text: words)
        }
    }

    /// "00:01:02.500" or "01:02.500".
    private static func seconds(_ text: Substring) -> Double? {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: " ")[0].split(separator: ":").map { Double($0) }
        return parts.contains(nil) ? nil : parts.compactMap(\.self).reduce(0) { $0 * 60 + $1 }
    }
}

extension Clip {
    /// Only an uploaded clip's player does.
    var saysWhenItEnds: Bool { if case .video = player { true } else { false } }
}

extension Session {
    /// The second to start an uploaded clip at. A clip that was nearly over starts again.
    fileprivate func placeToResume(_ clip: Clip) async -> Double {
        guard isSignedIn, let place = try? await api.place(inClip: clip.id), !place.completed else { return 0 }
        let isNearAnEnd = place.progressSeconds < 5 || place.progressSeconds > (clip.length ?? .infinity) - 5
        return isNearAnEnd ? 0 : place.progressSeconds
    }

    fileprivate func recordPlace(_ clip: Clip, at time: Double, of length: Double) {
        guard isSignedIn, time >= 1, length >= 1 else { return }
        Task {
            // The history is a convenience; nobody needs to hear that it missed a clip.
            try? await api.recordWatching(clip.id, seconds: min(Int(time), Int(length)), of: Int(length))
            changed(.history)
        }
    }
}

struct PlaceInClip: Decodable, Sendable {
    let progressSeconds: Double
    let completed: Bool
}

extension APIClient {
    func place(inClip id: UUID) async throws -> PlaceInClip { try await get("clips/\(id.path)/progress") }

    /// Most uploaded clips have none, which the API answers with an error.
    func captions(ofClip id: UUID) async throws -> [Caption] {
        Caption.list(webVTT: String(decoding: try await data(.get, "clips/\(id.path)/captions"), as: UTF8.self))
    }
}
