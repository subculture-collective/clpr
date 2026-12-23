import SwiftUI

struct SearchView: View {
    let api: APIClient
    @State private var screens = Screens()
    /// What is typed, and how the next search is narrowed.
    @State private var request = SearchRequest()
    /// The search on screen, or nil when there is nothing to search for.
    @State private var searched: SearchRequest?
    @State private var saved = SearchRequest.saved()
    @State private var suggestions: [Suggestion] = []
    @State private var isFiltering = false
    /// How many results the search on screen found, once it has answered.
    @State private var total: Int?
    /// The search being given a name, while it is being saved.
    @State private var naming: SearchRequest?
    @State private var name = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        ScreenStack(screens) {
            Group {
                if isTyping, !suggestions.isEmpty {
                    suggestionList
                } else if let searched {
                    results(searched)
                } else {
                    SearchStart(api: api, saved: $saved, search: search, open: open)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background)
            .navigationTitle("Search")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .top, spacing: 0) { scopePicker }
            .searchable(text: $request.text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search clips")
            .searchFocused($isFocused)
            .onSubmit(of: .search) { submit() }
            // A new scope, kind, sort or filter searches again at once.
            .onChange(of: narrowing) { submit() }
            .onChange(of: request.text) { if request.text.isEmpty { searched = nil } }
            .onChange(of: saved) { SearchRequest.save(saved) }
            .task(id: isTyping ? request.words : "") { await suggest() }
            .sheet(isPresented: $isFiltering) { SearchFilterView(api: api, request: $request) }
            .alert("Save search", isPresented: Binding { naming != nil } set: { if !$0 { naming = nil } }, presenting: naming) {
                search in
                TextField("Name (optional)", text: $name)
                Button("Save") { keep(search) }
                Button("Cancel", role: .cancel) {}
            }
            .destinations(api: api)
        }
    }

    private var narrowing: SearchRequest {
        var narrowing = request
        narrowing.text = ""
        return narrowing
    }

    /// Suggestions are for words that haven't been searched yet.
    private var isTyping: Bool {
        request.scope == .everything && request.words.count >= 2 && request.words != searched?.text
    }

    private func suggest() async {
        suggestions = []
        guard isTyping else { return }
        do {
            try await Task.sleep(for: .milliseconds(300))
            suggestions = try await api.suggestions(for: request.words)
        } catch {
            // Without suggestions, searching still works.
        }
    }

    private func submit() {
        var next = request
        next.text = request.words
        searched = next.text.isEmpty ? nil : next
        total = nil
    }

    private func keep(_ search: SearchRequest) {
        var kept = search
        kept.name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(100)).nonEmpty
        saved = Array(([kept] + saved).prefix(50))
    }

    private func search(_ text: String) {
        request.text = text
        isFocused = false
        submit()
    }

    private func open(_ saved: SearchRequest) {
        request = saved
        submit()
    }

    private var scopePicker: some View {
        Picker("Search in", selection: $request.scope) {
            ForEach(SearchRequest.Scope.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Theme.background)
    }

    private var suggestionList: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(suggestions, id: \.words) { suggestion in
                    Button { search(suggestion.words) } label: {
                        LinkRow(title: suggestion.words, detail: suggestion.kind)
                    }
                    .buttonStyle(.plain)
                    Rectangle().fill(Theme.border).frame(height: 1)
                }
            }
        }
    }

    // MARK: Results

    private func results(_ search: SearchRequest) -> some View {
        // The controls scroll with the results, which large text leaves no room to keep in place.
        hits(search, header: AnyView(VStack(spacing: 0) {
            controls(search)
            if let total, total > 0 {
                Text(total.counted("result"))
                    .font(Theme.data)
                    .foregroundStyle(Theme.textTertiary)
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if request.narrowsClips, !request.filterNames.isEmpty {
                ActiveFilters(
                    names: request.filterNames, remove: { request.remove($0) }, clear: { request.clearFilters() }
                )
            }
        }))
        // A new search starts at the top.
        .id(search)
    }

    private func controls(_ search: SearchRequest) -> some View {
        Wrapping { controlItems(search) }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
    }

    @ViewBuilder private func controlItems(_ search: SearchRequest) -> some View {
        if request.scope == .everything {
            menu("Show", request.type.title) {
                Picker("Show", selection: $request.type) {
                    ForEach(SearchRequest.Kind.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            }
        }
        if request.narrowsClips {
            menu("Sort", request.sort.title) {
                Picker("Sort", selection: $request.sort) {
                    ForEach(SearchRequest.Sort.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            }
            Button { isFiltering = true } label: {
                Text(request.filterNames.isEmpty ? "Filters" : "Filters (\(request.filterNames.count))").barControl()
            }
            .buttonStyle(.plain)
        }
        let isSaved = saved.contains { $0.unnamed == search.unnamed }
        Button {
            if isSaved {
                saved.removeAll { $0.unnamed == search.unnamed }
            } else {
                name = ""
                naming = search
            }
        } label: {
            Text(isSaved ? "Remove saved search" : "Save search").barControl()
        }
        .buttonStyle(.plain)
    }

    private func menu(_ name: String, _ value: String, @ViewBuilder content: () -> some View) -> some View {
        Menu(content: content) {
            HStack(spacing: 4) {
                Text(value)
                Image(systemName: "chevron.down").imageScale(.small).accessibilityHidden(true)
            }
            .barControl()
        }
        .accessibilityLabel("\(name): \(value)")
    }

    private func hits(_ search: SearchRequest, header: AnyView) -> some View {
        let type = search.shown
        let kind = type == .all ? "results" : type.title.lowercased()
        return PagedList(
            ListCopy(
                items: kind, emptyTitle: type == .all ? "Nothing found" : "No \(kind) found",
                emptyAdvice: search.filterNames.isEmpty ? search.scope.emptyAdvice : "Change or clear the filters."
            ),
            section: { (hit: SearchHit) in
                guard type == .all else { return nil }
                // "Clips" alone is the name of the first tab.
                return hit.kind == .clips ? "Matching clips" : hit.kind.title
            },
            header: header,
            fetch: { [api] in try await api.search(search, page: $0 ?? 1) { total = $0 } }
        ) { _, hit in
            row(hit)
        }
    }

    @ViewBuilder private func row(_ hit: SearchHit) -> some View {
        switch hit {
        case .clip(let clip):
            ClipCard(clip: clip)
        case .person(let person):
            Button { open(person) } label: {
                LinkRow(
                    title: person.displayName,
                    detail: "@\(person.username) · \(person.karmaPoints.counted("uppie"))",
                    portrait: .some(person.avatarUrl.flatMap(URL.init(string:))), note: person.bio?.nonEmpty
                )
            }
        case .game(let game):
            NavigationLink(value: ClipCollection(title: game.name, source: .category(id: game.id))) {
                LinkRow(title: game.name, detail: game.clipCount.counted("clip"))
            }
        case .tag(let tag):
            NavigationLink(value: tag) {
                // A tag can share its name and count with a category.
                LinkRow(
                    title: tag.label,
                    detail: ["Tag", tag.usageCount?.counted("clip")].compactMap(\.self).joined(separator: " · ")
                )
            }
        }
    }

    /// Creator pages are for streamers. Anyone else has a profile.
    private func open(_ person: SearchPerson) {
        Task {
            if let id = person.twitchId, await streams(id) {
                screens.path.append(ClipCollection(title: person.displayName, source: .creator(id: id)))
            } else {
                screens.path.append(UserRoute(username: person.username))
            }
        }
    }

    private func streams(_ twitchID: String) async -> Bool {
        do {
            _ = try await api.creator(id: twitchID)
            return true
        } catch {
            // If it can't be read for now, its page says so and offers to try again.
            return (error as? APIError)?.isMissing != true
        }
    }
}

/// Side by side, moving to a new line when out of room. Unlike `ViewThatFits`, it keeps each
/// view the same one while text grows.
struct Wrapping: Layout {
    var spacing: CGFloat = 16

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let placed = frames(subviews, in: proposal.width ?? .infinity)
        return CGSize(width: placed.map(\.maxX).max() ?? 0, height: placed.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, frames(subviews, in: bounds.width)) {
            let origin = CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY)
            subview.place(at: origin, proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(_ subviews: Subviews, in width: CGFloat) -> [CGRect] {
        var next = CGPoint.zero
        var line: CGFloat = 0
        return subviews.map { subview in
            let size = subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if next.x > 0, next.x + size.width > width {
                next = CGPoint(x: 0, y: next.y + line)
                line = 0
            }
            defer { next.x += size.width + spacing }
            line = max(line, size.height)
            return CGRect(origin: next, size: size)
        }
    }
}

/// What to search for before anything is typed: saved, recent and trending searches.
private struct SearchStart: View {
    let api: APIClient
    @Binding var saved: [SearchRequest]
    let search: (String) -> Void
    let open: (SearchRequest) -> Void
    @Environment(Session.self) private var session
    @State private var recent: [String] = []
    @State private var trending: [String] = []

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                VStack(spacing: 12) {
                    Text("Find a clip")
                        .font(Theme.title)
                        .foregroundStyle(Theme.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    Text("Search titles, creators and categories, or the exact words someone said.")
                        .font(Theme.body)
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                }
                .padding(24)
                if !saved.isEmpty { savedSearches }
                // Words are listed once, in the first list that has them.
                let kept = Set(saved.map(\.text))
                let recent = recent.filter { !kept.contains($0) }
                if !recent.isEmpty {
                    ClearableHeading(title: "Recent searches", message: "This removes them here and on clpr.tv.", clear: clearRecent)
                    words(recent)
                }
                let trending = trending.filter { !kept.contains($0) && !recent.contains($0) }
                if !trending.isEmpty {
                    ListHeading("Trending searches")
                    words(trending)
                }
            }
        }
        // Both lists are extras, so one that can't load is left out.
        .task(id: session.isSignedIn) {
            recent = session.isSignedIn ? (try? await api.searchHistory()) ?? [] : []
        }
        .task { trending = (try? await api.trendingSearches()) ?? [] }
    }

    private func clearRecent() {
        session.perform("clear your recent searches", failure: "Couldn't clear your recent searches.") {
            try await api.send(.delete, "search/history")
            recent = []
        }
    }

    @ViewBuilder private var savedSearches: some View {
        ClearableHeading(title: "Saved searches", message: "This removes every saved search from this device.") { saved = [] }
        ForEach(saved, id: \.self) { entry in
            HStack(spacing: 0) {
                // A named search still says what it searches for.
                let words = entry.name == nil ? nil : "“\(entry.text)”"
                Button { open(entry) } label: {
                    LinkRow(
                        title: entry.name ?? entry.text,
                        detail: [words, entry.summary.nonEmpty].compactMap(\.self).joined(separator: " · ").nonEmpty
                    )
                }
                .buttonStyle(.plain)
                Button { saved.removeAll { $0 == entry } } label: {
                    Image(systemName: "xmark")
                        .foregroundStyle(Theme.textSecondary)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .accessibilityLabel("Remove saved search \(entry.name ?? entry.text)")
                .padding(.trailing, 8)
            }
            Rectangle().fill(Theme.border).frame(height: 1)
        }
    }

    private func words(_ list: [String]) -> some View {
        ForEach(list, id: \.self) { text in
            Button { search(text) } label: {
                Text(text)
                    .font(Theme.body)
                    .foregroundStyle(Theme.link)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .padding(.horizontal, 16)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
    }
}

/// A list's heading, with a button that empties the list once the person confirms.
private struct ClearableHeading: View {
    let title: String
    let message: String
    let clear: () -> Void
    @State private var asksToClear = false

    var body: some View {
        HStack(alignment: .lastTextBaseline) {
            ListHeading(title)
            Button { asksToClear = true } label: { Text("Clear all").barControl() }
                .accessibilityLabel("Clear \(title.lowercased())")
                .fixedSize()
                .padding(.trailing, 16)
                .confirmationDialog("Clear \(title.lowercased())?", isPresented: $asksToClear, titleVisibility: .visible) {
                    Button("Clear all", role: .destructive, action: clear)
                } message: {
                    Text(message)
                }
        }
    }
}

private struct SearchFilterView: View {
    let api: APIClient
    @Binding var request: SearchRequest
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Loaded("filters", load: { [api] in try await api.filterOptions() }) { $options in
                Form {
                    Picker("Time", selection: $request.age) {
                        ForEach(SearchRequest.Age.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.navigationLink)
                    .listRowBackground(Theme.surface)
                    FilterPicker("Category", any: "Any category", selection: $request.category, options: options.categories)
                    FilterPicker("Language", any: "Any language", selection: $request.language, options: options.languages)
                }
                .themedForm()
            }
            .navigationTitle("Filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Clear all") { request.clearFilters() }
                        .disabled(request.filterNames.isEmpty)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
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
