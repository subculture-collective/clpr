import Foundation

struct ClipTag: Decodable, Identifiable, Hashable, Sendable {
    let id: UUID
    let name: String
    let slug: String
    let lane: String?
    let displayName: String?
    var usageCount: Int?
    /// In the tag tree: how many tags are under this one, and which.
    var childCount: Int?
    var children: [ClipTag]?

    var label: String {
        if let displayName, !displayName.isEmpty { return displayName }
        return name.withoutTagPrefix
    }

    /// Length and language tags describe a clip but aren't shown as its tags.
    var isChip: Bool {
        let lane = lane ?? (slug.hasPrefix("duration/") ? "duration" : slug.hasPrefix("lang/") ? "language" : "community")
        return lane != "duration" && lane != "language"
    }
}

extension String {
    /// Some tags are stored with a prefix, like "Language: ".
    var withoutTagPrefix: String {
        replacing(/^((taxonomy|content|game|language|lang|duration|community|streamer):\s*)+/.ignoresCase(), with: "")
    }
}

extension [ClipTag] {
    /// One tag for each name a person would read, keeping the first.
    func uniqueByLabel() -> [ClipTag] {
        var seen = Set<String>()
        return filter { seen.insert($0.label.lowercased().filter { $0.isLetter || $0.isNumber }).inserted }
    }
}

/// The API sends null for some empty lists.
struct TagResponse: Decodable { let tags: [ClipTag]? }

extension APIClient {
    func popularTags() async throws -> [ClipTag] {
        let found: TagResponse = try await get("tags", query: ["sort": "popularity", "limit": "100"])
        return found.tags ?? []
    }

    func tags(ofClip id: UUID) async throws -> [ClipTag] {
        let found: TagResponse = try await get("clips/\(id.path)/tags")
        return (found.tags ?? []).filter(\.isChip).uniqueByLabel()
    }

    func clips(relatedTo id: UUID) async throws -> [Clip] {
        let found: ListEnvelope<Clip> = try await get("clips/\(id.path)/related", query: ["limit": "6"])
        return found.data ?? []
    }
}
