import SwiftUI

struct FeedView: View {
    let api: APIClient
    @State private var choice = FeedChoice.saved()
    @State private var isFiltering = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Feed", selection: $choice.scope) {
                    ForEach(FeedChoice.Scope.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                switch choice.scope {
                case .all: all
                case .following: FollowingFeed(api: api)
                }
            }
            .background(Theme.background)
            .navigationTitle("Clips")
            // The controls stay above the list, where a large title can't collapse.
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink(value: SubmitRoute()) { Label("Submit a clip", systemImage: "plus") }
                }
            }
            .destinations(api: api)
            .sheet(isPresented: $isFiltering) { FeedFilterView(api: api, choice: $choice) }
            .onChange(of: choice) { choice.save() }
        }
    }

    @ViewBuilder private var all: some View {
        SortBar(choice: $choice, sorts: FeedChoice.Sort.allCases) {
            Button {
                isFiltering = true
            } label: {
                Label(
                    choice.filterNames.isEmpty ? "Filters" : "Filters (\(choice.filterNames.count))",
                    systemImage: "line.3.horizontal.decrease"
                )
                .barControl()
            }
            .buttonStyle(.plain)
        }
        if !choice.filterNames.isEmpty {
            ActiveFilters(names: choice.filterNames, remove: { choice.remove($0) }, clear: { choice.clearFilters() })
        }
        ClipPages(api: api, choice: choice)
    }
}

/// The filters that are on, each with a way to take it off.
struct ActiveFilters: View {
    let names: [String]
    let remove: (String) -> Void
    let clear: () -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(names, id: \.self) { name in
                    Button {
                        remove(name)
                    } label: {
                        HStack(spacing: 6) {
                            Text(name)
                            Image(systemName: "xmark").accessibilityHidden(true)
                        }
                        .font(Theme.body)
                        .foregroundStyle(Theme.textPrimary)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .background(Theme.surface)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove filter: \(name)")
                }
                Button(action: clear) {
                    Text("Clear all").barControl()
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
        .scrollIndicators(.hidden)
    }
}

/// The sort menu, and whatever else belongs beside it.
struct SortBar<Trailing: View>: View {
    @Binding var choice: FeedChoice
    let sorts: [FeedChoice.Sort]
    @ViewBuilder var trailing: Trailing
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(spacing: 12))
        layout {
            Menu {
                Picker("Sort", selection: $choice.sort) {
                    ForEach(sorts, id: \.self) { Text($0.title).tag($0) }
                }
                if choice.usesTimeframe {
                    Picker("Time", selection: $choice.timeframe) {
                        ForEach(FeedChoice.Timeframe.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                }
            } label: {
                Label(choice.sortSummary, systemImage: "arrow.up.arrow.down").barControl()
            }
            .accessibilityLabel("Sort: \(choice.sortSummary)")
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            trailing
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.bottom, 4)
    }
}

extension View {
    /// A text control in a bar above a list.
    func barControl() -> some View {
        font(Theme.title)
            .foregroundStyle(Theme.link)
            .frame(minHeight: 44)
            .contentShape(.rect)
    }
}

/// The feed's clips, starting over whenever the choice changes.
struct ClipPages: View {
    let api: APIClient
    let choice: FeedChoice
    /// What to say when there is nothing, where the feed's own advice doesn't fit.
    var empty: ListCopy?

    var body: some View {
        PagedList(
            empty ?? ListCopy(items: "clips", emptyTitle: emptyTitle, emptyAdvice: emptyAdvice),
            header: choice.sort == .trending ? AnyView(Self.trendingNote) : nil,
            fetch: { [api, choice] in try await api.feed(choice, after: $0) }
        ) { index, clip in
            NavigationLink(value: clip) { ClipRow(clip: clip, rank: choice.sort == .new ? nil : index + 1) }
        }
        .id(choice)
    }

    private static var trendingNote: some View {
        Text("Ranked by new views, votes and comments (estimated).")
            .font(Theme.data)
            .foregroundStyle(Theme.textTertiary)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var emptyTitle: String {
        if !choice.filterNames.isEmpty { return "No clips match" }
        return choice.sort == .trending ? "Nothing is trending yet" : "No clips yet"
    }

    private var emptyAdvice: String {
        if !choice.filterNames.isEmpty { return "Change or clear the filters." }
        if choice.usesTimeframe, choice.timeframe != .all { return "Try a longer time, or pull down to check again." }
        return "Pull down to check again."
    }
}

private struct FollowingFeed: View {
    let api: APIClient
    @Environment(Session.self) private var session

    var body: some View {
        if session.isSignedIn {
            ClipList(
                emptyTitle: "Nothing from your follows yet",
                emptyAdvice: "Follow creators from their pages, and their new clips show up here.",
                emptyActions: {
                    AnyView(
                        NavigationLink(value: BrowseView.Section.creators) { Text("Find creators").barControl() }
                    )
                },
                fetch: { try await api.followingFeed(page: $0) }
            )
        } else {
            ContentUnavailableView {
                Text("Clips from creators you follow").font(Theme.title)
            } description: {
                Text("Sign in to follow creators and see their new clips here.").font(Theme.body)
            } actions: {
                Button("Sign in") {
                    session.perform("see clips from creators you follow", failure: "Couldn't load your follows.") {}
                }
                .buttonStyle(.primary)
                .padding(.horizontal, 32)
            }
            .frame(maxHeight: .infinity)
        }
    }
}
