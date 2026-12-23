import SwiftUI

struct FeedFilterView: View {
    let api: APIClient
    @Binding var choice: FeedChoice
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Loaded("filters", load: { [api] in try await api.filterOptions() }) { $options in
                Form {
                    FilterPicker("Category", any: "Any category", selection: $choice.category, options: options.categories)
                    FilterPicker("Tag", any: "Any tag", selection: $choice.tag, options: options.tags)
                    FilterPicker("Length", any: "Any length", selection: $choice.length, options: FeedChoice.lengths)
                    FilterPicker("Language", any: "Any language", selection: $choice.language, options: options.languages)
                    Toggle("Hide mature clips", isOn: $choice.hidesMature)
                        .listRowBackground(Theme.surface)
                }
                .themedForm()
            }
            .navigationTitle("Filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Clear all") { choice.clearFilters() }
                        .disabled(choice.filterNames.isEmpty)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
    }
}

/// A filter that is off or one of the things the API lists.
struct FilterPicker: View {
    private let title: String
    private let any: String
    @Binding private var selection: FeedChoice.Named?
    private let options: [FeedChoice.Named]

    init(_ title: String, any: String, selection: Binding<FeedChoice.Named?>, options: [FeedChoice.Named]) {
        self.title = title
        self.any = any
        _selection = selection
        self.options = options
    }

    var body: some View {
        // The saved one stays choosable when it is no longer among the popular ones.
        let all = selection.map { options.contains($0) ? options : [$0] + options } ?? options
        Picker(title, selection: $selection) {
            Text(any).tag(FeedChoice.Named?.none)
            ForEach(all) { Text($0.name).tag(FeedChoice.Named?.some($0)) }
        }
        .pickerStyle(.navigationLink)
        .listRowBackground(Theme.surface)
    }
}

/// What can be chosen in the filters.
struct FilterOptions: Sendable {
    let categories: [FeedChoice.Named]
    let tags: [FeedChoice.Named]
    let languages: [FeedChoice.Named]
}

extension APIClient {
    func filterOptions() async throws -> FilterOptions {
        async let games = categories(page: 1)
        async let found = popularTags()
        let (categories, tags) = try await (games.items, found)
        return FilterOptions(
            categories: categories.map { .init(id: $0.twitchGameId, name: $0.name) },
            tags: tags.filter(\.isChip).uniqueByLabel().map { .init(id: $0.slug, name: $0.label) },
            languages: tags.filter { $0.lane == "language" }.map { .init(id: $0.slug, name: $0.label) }
        )
    }
}
