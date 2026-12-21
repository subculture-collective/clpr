import Observation

@MainActor
@Observable
final class ClipListModel {
    enum Phase: Equatable {
        case loading
        case loaded
        case failed(APIError)
    }

    private(set) var phase = Phase.loading
    private(set) var clips: [Clip] = []
    /// The page to request next, or nil at the end of the feed.
    private(set) var nextPage: Int?
    private(set) var pagingError: APIError?
    private(set) var refreshError: APIError?

    private let fetch: @Sendable (Int) async throws -> ClipPage
    /// Changes on every reload, so a page requested before it cannot be appended after it.
    private var generation = 0

    init(fetch: @escaping @Sendable (Int) async throws -> ClipPage) {
        self.fetch = fetch
    }

    /// Loads page 1. Clips already on screen stay there if it fails.
    func reload() async {
        generation += 1
        let current = generation
        if phase != .loaded { phase = .loading }
        do {
            let page = try await fetch(1)
            guard current == generation else { return }
            clips = page.data
            nextPage = page.meta.hasNext ? 2 : nil
            pagingError = nil
            refreshError = nil
            phase = .loaded
        } catch is CancellationError {
            // The screen went away; its next appearance loads again.
        } catch {
            guard current == generation else { return }
            let error = error as? APIError ?? .invalidResponse
            if phase == .loaded { refreshError = error } else { phase = .failed(error) }
        }
    }

    /// Clears the error so the feed shows its loading footer, which requests the page again.
    func retryNextPage() {
        pagingError = nil
    }

    func loadNextPage() async {
        guard let number = nextPage else { return }
        let current = generation
        do {
            let page = try await fetch(number)
            guard current == generation, number == nextPage else { return }
            // The ranking moves between requests, so a clip can appear on two pages.
            let seen = Set(clips.map(\.id))
            clips += page.data.filter { !seen.contains($0.id) }
            nextPage = page.meta.hasNext ? number + 1 : nil
        } catch is CancellationError {
        } catch {
            guard current == generation else { return }
            pagingError = error as? APIError ?? .invalidResponse
        }
    }
}
