import Foundation

/// The part of a clip that the home screen shows. The app's own `Clip` would bring most of the app along.
struct TopClip: Decodable {
    let id: UUID
    let title: String
    let broadcasterName: String
    let thumbnailUrl: String?
    let isNsfw: Bool

    /// The first clip in the feed's answer, or nil when there is none. Mature clips are never on the home screen.
    static func first(in answer: Data) throws -> TopClip? {
        struct Feed: Decodable { let clips: [TopClip]? }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(Feed.self, from: answer).clips?.first { !$0.isNsfw }
    }
}
