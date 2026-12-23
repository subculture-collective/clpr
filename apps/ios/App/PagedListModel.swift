import Observation

struct Page<Item: Sendable, Cursor: Sendable>: Sendable {
    let items: [Item]
    /// Asks for the page after this one; nil on the last page.
    let next: Cursor?
}

@MainActor
@Observable
final class PagedListModel<Item: Identifiable & Sendable, Cursor: Hashable & Sendable> {
    enum Phase: Equatable {
        case loading
        case loaded
        case failed(APIError)
    }

    private(set) var phase = Phase.loading
    private(set) var items: [Item] = []
    /// The page to request next, or nil at the end of the list.
    private(set) var next: Cursor?
    private(set) var pagingError: APIError?
    private(set) var refreshError: APIError?

    private let fetch: @Sendable (Cursor?) async throws -> Page<Item, Cursor>
    /// Changes on every reload, so a page requested before it cannot be appended after it.
    private var generation = 0

    /// `fetch` receives nil for the first page.
    init(fetch: @escaping @Sendable (Cursor?) async throws -> Page<Item, Cursor>) {
        self.fetch = fetch
    }

    /// Loads the first page. Items already on screen stay there if it fails.
    func reload() async {
        generation += 1
        let current = generation
        if phase != .loaded { phase = .loading }
        do {
            let page = try await fetch(nil)
            guard current == generation else { return }
            items = page.items
            next = page.next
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

    /// Changes what is on screen after the person did something to it.
    func update(_ change: (inout [Item]) -> Void) {
        change(&items)
    }

    /// Clears the error so the list shows its loading footer, which requests the page again.
    func retryNextPage() {
        pagingError = nil
    }

    func loadNextPage() async {
        guard let cursor = next else { return }
        let current = generation
        do {
            let page = try await fetch(cursor)
            guard current == generation, cursor == next else { return }
            // The ranking moves between requests, so an item can appear on two pages.
            let seen = Set(items.map(\.id))
            items += page.items.filter { !seen.contains($0.id) }
            next = page.next
        } catch is CancellationError {
        } catch {
            guard current == generation else { return }
            pagingError = error as? APIError ?? .invalidResponse
        }
    }
}
