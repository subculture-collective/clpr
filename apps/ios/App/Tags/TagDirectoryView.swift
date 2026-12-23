import SwiftUI

/// What the tag directory starts with. `groups` are the top of the tag tree.
struct TagOverview: Sendable {
    let trending: [ClipTag]
    let popular: [ClipTag]
    let groups: [ClipTag]
}

/// One group of the tag tree, which has its own screen.
struct TagGroup: Hashable {
    let slug: String
    let label: String
}

extension APIClient {
    func tagOverview() async throws -> TagOverview {
        async let trending: TagResponse = get("tags", query: ["sort": "trending", "limit": "16"])
        async let popular = popularTags()
        async let tree: TagResponse = get("tags/tree")
        let (rising, all, groups) = try await (trending.tags ?? [], popular, tree.tags ?? [])
        // A tag is listed once: the popular ones leave out what is already trending.
        let shown = rising.asChips()
        let labels = Set(shown.map(\.label))
        return TagOverview(trending: shown, popular: all.asChips().filter { !labels.contains($0.label) }, groups: groups)
    }

    func tags(inGroup slug: String) async throws -> [ClipTag] {
        let found: TagResponse = try await get("tags/tree", query: ["root": slug, "limit": "500"])
        return (found.tags ?? []).flatMap { $0.children ?? [] }
    }

    func tags(matching text: String, limit: Int = 40) async throws -> [ClipTag] {
        let found: TagResponse = try await get("tags/search", query: ["q": text, "limit": "\(limit)"])
        return (found.tags ?? []).asChips()
    }
}

private extension [ClipTag] {
    func asChips() -> [ClipTag] { filter(\.isChip).uniqueByLabel() }
}

/// Tags: search, what is trending and popular, and every group of them.
struct TagDirectoryView: View {
    let api: APIClient
    @State private var text = ""

    private var typed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Group {
            if typed.count >= 2 {
                Loaded("tags", load: { [api, typed] in
                    try await Task.sleep(for: .milliseconds(300))
                    return try await api.tags(matching: typed)
                }) { $tags in
                    ScrollView {
                        if tags.isEmpty {
                            Text("No tags match “\(typed)”.")
                                .font(Theme.body)
                                .foregroundStyle(Theme.textSecondary)
                                .padding(16)
                        } else {
                            TagChips(tags: tags).padding(.top, 8)
                        }
                    }
                }
                .id(typed)
            } else {
                Loaded("tags", load: { [api] in try await api.tagOverview() }) { $found in
                    overview(found)
                }
            }
        }
        .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search tags")
    }

    private func overview(_ found: TagOverview) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                if !found.trending.isEmpty {
                    ListHeading("Trending this week")
                    TagChips(tags: found.trending)
                }
                if !found.popular.isEmpty {
                    ListHeading("Popular tags")
                    TagChips(tags: found.popular)
                }
                if !found.groups.isEmpty { ListHeading("Tag groups") }
                ForEach(found.groups) { group in
                    NavigationLink(value: TagGroup(slug: group.slug, label: group.label)) {
                        LinkRow(title: group.label, detail: group.childCount?.counted("tag"))
                    }
                    .buttonStyle(.plain)
                    Rectangle().fill(Theme.border).frame(height: 1)
                }
            }
        }
    }
}

/// Tags side by side, each opening its clips.
private struct TagChips: View {
    let tags: [ClipTag]
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // Large text needs the whole width.
        let columns = [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 300 : 140), spacing: 8)]
        LazyVGrid(columns: columns, spacing: 8) {
            ForEach(tags) { tag in
                NavigationLink(value: tag) {
                    Text(tag.label)
                        .font(Theme.body)
                        .foregroundStyle(Theme.textPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, minHeight: 44, maxHeight: .infinity)
                        .background(Theme.surface)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    ["Tag, \(tag.label)", tag.usageCount?.counted("clip")].compactMap(\.self)
                        .joined(separator: ", ")
                )
            }
        }
        .padding(.horizontal, 16)
    }
}

/// The tags under one group of the tree.
struct TagGroupView: View {
    let group: TagGroup
    let api: APIClient

    var body: some View {
        PagedList(
            ListCopy(items: "tags", emptyTitle: "No tags here", emptyAdvice: "Nothing is filed under \(group.label) yet."),
            fetch: { [api, slug = group.slug] (_: Int?) in Page(items: try await api.tags(inGroup: slug), next: nil) }
        ) { _, tag in
            NavigationLink(value: tag) {
                LinkRow(title: tag.label, detail: tag.usageCount?.counted("clip"))
            }
        }
        .navigationTitle(group.label)
        .navigationBarTitleDisplayMode(.inline)
    }
}
