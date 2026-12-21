import SwiftUI

struct ClipSearch: Hashable {
    /// Raw values are the API's query parameters.
    enum Scope: String, CaseIterable {
        case everything = "q"
        /// Clips whose transcript contains exactly these words, in this order.
        case said
    }

    let text: String
    let scope: Scope

    /// Returns nil when there is nothing to search for.
    init?(text: String, scope: Scope) {
        // The API accepts phrases of up to 200 characters.
        let trimmed = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
        guard !trimmed.isEmpty else { return nil }
        self.text = trimmed
        self.scope = scope
    }
}

struct SearchView: View {
    let api: APIClient
    @State private var text = ""
    @State private var scope = ClipSearch.Scope.everything
    @State private var search: ClipSearch?

    var body: some View {
        NavigationStack {
            Group {
                if let search {
                    ClipListView(
                        showsRanks: false, emptyTitle: "No clips found",
                        emptyAdvice: search.scope == .said
                            ? "No transcript has those exact words. Try fewer words."
                            : "Check the spelling or try fewer words.",
                        fetch: { try await api.search(search, page: $0) }
                    )
                    .id(search)
                } else {
                    ContentUnavailableView {
                        Text("Find a clip").font(Theme.title)
                    } description: {
                        Text("Search titles, creators and categories, or the exact words someone said.")
                            .font(Theme.body)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background)
            .navigationTitle("Search")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .top, spacing: 0) { scopePicker }
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search clips")
            .onSubmit(of: .search) { submit() }
            .onChange(of: scope) { submit() }
            .onChange(of: text) { if text.isEmpty { search = nil } }
            .clipDestination(api: api)
        }
    }

    private var scopePicker: some View {
        Picker("Search in", selection: $scope) {
            Text("Everything").tag(ClipSearch.Scope.everything)
            Text("Said in clip").tag(ClipSearch.Scope.said)
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Theme.background)
    }

    private func submit() {
        search = ClipSearch(text: text, scope: scope)
    }
}

extension Clip {
    /// The transcript excerpt with matched words emphasized instead of marked.
    var excerpt: AttributedString? {
        guard let transcriptSnippet, !transcriptSnippet.isEmpty else { return nil }
        var result = AttributedString()
        for (index, part) in transcriptSnippet.split(separator: "\u{E000}", omittingEmptySubsequences: false).enumerated() {
            let pieces = part.split(separator: "\u{E001}", maxSplits: 1, omittingEmptySubsequences: false)
            guard index > 0, pieces.count == 2 else {
                result += AttributedString(part.replacing("\u{E001}", with: ""))
                continue
            }
            var match = AttributedString(pieces[0])
            match.foregroundColor = Theme.textPrimary
            match.underlineStyle = .single
            result += match + AttributedString(pieces[1].replacing("\u{E001}", with: ""))
        }
        return result
    }
}
