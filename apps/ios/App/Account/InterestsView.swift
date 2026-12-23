import SwiftUI

/// The topics and tags someone wants to see more of.
struct InterestsView: View {
    let api: APIClient
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        InterestsChooser(api: api, isFirstTime: false) { dismiss() }
            .navigationTitle("Your interests")
            .navigationBarTitleDisplayMode(.inline)
    }
}

/// Offered after a first sign-in. It can always be skipped.
struct InterestsSheet: View {
    let api: APIClient
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            InterestsChooser(api: api, isFirstTime: true) { dismiss() }
                .navigationTitle("Set up your feed")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Skip for now") { dismiss() }.tint(Theme.textPrimary)
                    }
                }
        }
        .tint(Theme.link)
    }
}

private struct Choices: Sendable {
    let creators: [Creator]
    let topics: [Topic]
    let tags: [ClipTag]
    let chosen: Interests?
}

extension APIClient {
    /// The featured topics, and any other that is already chosen, so it can be taken back.
    fileprivate func topicsToChoose(chosen: [String]) async throws -> [Topic] {
        let featured = try await featuredTopics()
        let others = Set(chosen).subtracting(featured.map(\.slug))
        if others.isEmpty { return featured }
        let all: TopicResponse = try await get("categories")
        return featured + (all.categories ?? []).filter { others.contains($0.slug) }
    }
}

extension [ClipTag] {
    /// The most used tags, and any other that is already chosen, by its ID.
    func toChoose(chosen: [String]) -> [ClipTag] {
        let offered = filter(\.isChip).uniqueByLabel().prefix(24)
        let others = Set(chosen).subtracting(offered.map(\.id.path))
        return offered + filter { others.contains($0.id.path) }
    }
}

/// The first time, it also offers creators to follow.
private struct InterestsChooser: View {
    let api: APIClient
    let isFirstTime: Bool
    let done: () -> Void

    var body: some View {
        Loaded("choices") { [api, isFirstTime] in
            var creators: [Creator] = []
            if isFirstTime {
                var seen: Set<String> = []
                creators = try await api.creators().map(\.creator).filter { seen.insert($0.broadcasterId).inserted }
            }
            let chosen = isFirstTime ? nil : try await api.interests()
            return Choices(
                creators: Array(creators.prefix(18)),
                topics: try await api.topicsToChoose(chosen: chosen?.preferredTopics ?? []),
                tags: try await api.popularTags().toChoose(chosen: chosen?.preferredTags ?? []), chosen: chosen
            )
        } content: { choices in
            InterestsForm(api: api, choices: choices.wrappedValue, isFirstTime: isFirstTime, done: done)
        }
    }
}

private struct InterestsForm: View {
    /// The API takes this many of each.
    private static let most = 10

    let api: APIClient
    let choices: Choices
    let isFirstTime: Bool
    let done: () -> Void
    @State private var creators: Set<String> = []
    @State private var topics: Set<String>
    @State private var tags: Set<String>
    @State private var problem: String?
    @State private var isSaving = false

    init(api: APIClient, choices: Choices, isFirstTime: Bool, done: @escaping () -> Void) {
        self.api = api
        self.choices = choices
        self.isFirstTime = isFirstTime
        self.done = done
        _topics = State(initialValue: Set(choices.chosen?.preferredTopics ?? []))
        _tags = State(initialValue: Set(choices.chosen?.preferredTags ?? []))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("All choices are optional.").font(Theme.body).foregroundStyle(Theme.textSecondary)
                if isFirstTime {
                    group("Who do you watch?", choices.creators.map { ($0.broadcasterId, $0.broadcasterName) }, $creators)
                }
                group("Topics", choices.topics.map { ($0.slug, $0.name) }, $topics)
                group("Tags", choices.tags.map { ($0.id.path, $0.label) }, $tags)
                if let problem {
                    Text(problem).font(Theme.body).foregroundStyle(Theme.warning)
                }
                Button(action: save) {
                    if isSaving { ProgressView().accessibilityLabel("Saving") } else { Text("Save") }
                }
                .buttonStyle(.primary)
                .disabled(isSaving || isFirstTime && creators.isEmpty && topics.isEmpty && tags.isEmpty)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private func group(_ title: String, _ options: [(String, String)], _ chosen: Binding<Set<String>>) -> some View {
        if !options.isEmpty {
            Text(title).font(Theme.title).foregroundStyle(Theme.textPrimary).accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 8)], spacing: 8) {
                ForEach(options, id: \.0) { id, name in
                    let isSelected = chosen.wrappedValue.contains(id)
                    Button {
                        if isSelected { chosen.wrappedValue.remove(id) } else { chosen.wrappedValue.insert(id) }
                    } label: {
                        Text(isSelected ? "✓ \(name)" : name)
                            .font(Theme.body)
                            .foregroundStyle(Theme.textPrimary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(Theme.surface)
                            .border(isSelected ? Theme.link : Theme.border)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .disabled(!isSelected && chosen.wrappedValue.count >= Self.most)
                    .accessibilityLabel(name)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
    }

    private func save() {
        isSaving = true
        problem = nil
        Task {
            defer { isSaving = false }
            do {
                if isFirstTime {
                    try await api.finishOnboarding(creators: Array(creators), topics: Array(topics), tags: Array(tags))
                } else {
                    try await api.saveInterests(topics: Array(topics), tags: Array(tags))
                }
                done()
            } catch is CancellationError {
            } catch {
                problem = "That didn't save. \((error as? APIError ?? .invalidResponse).advice)"
            }
        }
    }
}
