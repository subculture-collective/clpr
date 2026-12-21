import SwiftUI

struct FeedView: View {
    @State private var model: FeedModel
    @State private var attempt = 0
    private let api: APIClient

    init(api: APIClient) {
        self.api = api
        _model = State(initialValue: FeedModel { try await api.clips(page: $0) })
    }

    var body: some View {
        NavigationStack {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.background)
                .navigationTitle("Hot clips")
                .navigationDestination(for: Clip.self) { clip in
                    ClipDetailView(clip: clip) { try await api.clip(id: clip.id) }
                }
        }
        .task(id: attempt) {
            if model.phase != .loaded { await model.reload() }
        }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .loading:
            ProgressView("Loading clips")
                .font(Theme.body)
                .foregroundStyle(Theme.textSecondary)
        case .failed(let error):
            ContentUnavailableView {
                Text(error.title).font(Theme.title)
            } description: {
                Text(error.advice).font(Theme.body)
            } actions: {
                retryButton { attempt += 1 }
            }
        case .loaded:
            feed
        }
    }

    private var feed: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                if let error = model.refreshError {
                    notice("Couldn't refresh. These clips may be out of date. \(error.advice)")
                }
                ForEach(Array(model.clips.enumerated()), id: \.element.id) { index, clip in
                    NavigationLink(value: clip) {
                        ClipRow(clip: clip, rank: index + 1)
                    }
                    .buttonStyle(.plain)
                    Rectangle().fill(Theme.border).frame(height: 1)
                }
                if model.nextPage != nil { pagingFooter }
            }
        }
        .overlay {
            if model.clips.isEmpty {
                ContentUnavailableView {
                    Text("No clips yet").font(Theme.title)
                } description: {
                    Text("Pull down to check again.").font(Theme.body)
                }
            }
        }
        .refreshable { await model.reload() }
    }

    @ViewBuilder private var pagingFooter: some View {
        if let error = model.pagingError {
            VStack(spacing: 12) {
                notice("Couldn't load more clips. \(error.advice)")
                retryButton { model.retryNextPage() }
            }
            .padding(.vertical, 24)
        } else {
            ProgressView()
                .accessibilityLabel("Loading more clips")
                .padding(24)
                .task(id: model.nextPage) { await model.loadNextPage() }
        }
    }

    private func notice(_ text: String) -> some View {
        Text(text)
            .font(Theme.body)
            .foregroundStyle(Theme.warning)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func retryButton(action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text("Try again")
                .font(Theme.title)
                .foregroundStyle(Theme.background)
                .padding(.horizontal, 24)
                .frame(minHeight: 44)
                .background(Theme.action)
        }
        .buttonStyle(.plain)
    }
}

extension APIError {
    var title: String {
        switch self {
        case .offline: "You're offline"
        case .rateLimited: "Too many requests"
        case .server, .invalidResponse: "Clips are unavailable"
        }
    }

    var advice: String {
        switch self {
        case .offline: "Check your connection and try again."
        case .rateLimited(let seconds?): "Try again in \(seconds) seconds."
        case .rateLimited(nil), .server, .invalidResponse: "Try again in a moment."
        }
    }
}
