import SwiftUI
import WidgetKit

/// Today's top clip on the home screen. It needs no account, so it knows nothing of the app's.
@main
struct TopClipWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "TopClip", provider: TopClipProvider()) { TopClipView(entry: $0) }
            .configurationDisplayName("Top clip today")
            .description("The day's top clip on clpr. Tap it to watch.")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct TopClipEntry: TimelineEntry, Codable {
    var date = Date.now
    /// The clip's, or what to say without one.
    let title: String
    var channel: String?
    var page: URL?
    var picture: Data?
}

struct TopClipProvider: TimelineProvider {
    private static let saved = URL.cachesDirectory.appending(path: "top-clip.json")

    /// Drawn as grey bars.
    func placeholder(in context: Context) -> TopClipEntry {
        TopClipEntry(title: "The title of the clip", channel: "Its channel")
    }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (TopClipEntry) -> Void) {
        Task { completion(await entry()) }
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<TopClipEntry>) -> Void) {
        Task { completion(Timeline(entries: [await entry()], policy: .after(.now + 3600))) }
    }

    private func entry() async -> TopClipEntry {
        do {
            let entry = try await load()
            try? JSONEncoder().encode(entry).write(to: Self.saved)
            return entry
        } catch {
            // The clip that is there stays until the next hour.
            let last = try? JSONDecoder().decode(TopClipEntry.self, from: Data(contentsOf: Self.saved))
            return last ?? TopClipEntry(title: "See it in clpr")
        }
    }

    private func load() async throws -> TopClipEntry {
        guard let server = Bundle.main.object(forInfoDictionaryKey: "CLPRAPIBaseURL") as? String,
              let feed = URL(string: "\(server)/feeds/clips?sort=top&timeframe=day&limit=20") else {
            preconditionFailure("CLPRAPIBaseURL is missing from Info.plist")
        }
        let session = URLSession(configuration: .ephemeral)
        guard let clip = try TopClip.first(in: try await session.data(from: feed).0) else {
            return TopClipEntry(title: "No clips yet today")
        }
        var picture: Data?
        if let url = clip.thumbnailUrl.flatMap(URL.init), let (data, _) = try? await session.data(from: url),
           let image = UIImage(data: data) {
            // A widget may not show a picture much larger than the screen.
            let scale = min(1, 800 / max(image.size.width, image.size.height))
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            picture = await image.byPreparingThumbnail(ofSize: size)?.jpegData(compressionQuality: 0.85)
        }
        return TopClipEntry(
            title: clip.title, channel: clip.broadcasterName,
            page: URL(string: "https://clpr.tv/clip/\(clip.id.uuidString.lowercased())"), picture: picture
        )
    }
}

struct TopClipView: View {
    let entry: TopClipEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Top clip today").font(Theme.data).foregroundStyle(Theme.link)
            Text(entry.title).font(Theme.title).lineLimit(2)
            if let channel = entry.channel { Text(channel).font(Theme.body).lineLimit(1) }
        }
        .foregroundStyle(Theme.textPrimary)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .containerBackground(for: .widget) {
            Theme.surface
                .overlay {
                    if let image = entry.picture.flatMap(UIImage.init) { Image(uiImage: image).resizable().scaledToFill() }
                }
                // Keeps the words readable on any picture.
                .overlay {
                    LinearGradient(stops: [
                        .init(color: Theme.background.opacity(0), location: 0.2),
                        .init(color: Theme.background.opacity(0.8), location: 0.5),
                        .init(color: Theme.background.opacity(0.95), location: 1),
                    ], startPoint: .top, endPoint: .bottom)
                }
        }
        .widgetURL(entry.page)
    }
}
