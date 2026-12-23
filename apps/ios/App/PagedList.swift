import SwiftUI

struct ListCopy {
    /// What the list holds, in lowercase and plural: "clips".
    let items: String
    let emptyTitle: String
    let emptyAdvice: String
}

/// A list that loads more as it scrolls. Give it a new `id` to start over with a
/// different `fetch`; SwiftUI then cancels the old list's requests.
struct PagedList<Item: Identifiable & Sendable, Cursor: Hashable & Sendable, Row: View>: View {
    private let copy: ListCopy
    private let version: Int
    private let section: (Item) -> String?
    private let row: (Int, Item) -> Row
    private let header: AnyView?
    private let emptyActions: () -> AnyView
    @State private var model: PagedListModel<Item, Cursor>
    @State private var attempt = 0
    @State private var loadedVersion: Int?

    /// Shows a heading above each run of items for which `section` returns the same text.
    /// Loads again, behind what it shows, when `version` changes.
    /// A `header` scrolls with the items and stays while they load or fail.
    init(
        _ copy: ListCopy, version: Int = 0, section: @escaping (Item) -> String? = { _ in nil },
        header: AnyView? = nil, emptyActions: @escaping () -> AnyView = { AnyView(EmptyView()) },
        fetch: @escaping @Sendable (Cursor?) async throws -> Page<Item, Cursor>,
        @ViewBuilder row: @escaping (Int, Item) -> Row
    ) {
        self.copy = copy
        self.version = version
        self.section = section
        self.header = header
        self.emptyActions = emptyActions
        self.row = row
        _model = State(initialValue: PagedListModel(fetch: fetch))
    }

    /// Shows a list whose items the screen changes too.
    init(_ copy: ListCopy, model: PagedListModel<Item, Cursor>, @ViewBuilder row: @escaping (Int, Item) -> Row) {
        self.copy = copy
        version = 0
        section = { _ in nil }
        header = nil
        emptyActions = { AnyView(EmptyView()) }
        self.row = row
        _model = State(initialValue: model)
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background)
            .task(id: [attempt, version]) {
                if model.phase == .loaded && version == loadedVersion { return }
                await model.reload()
                if !Task.isCancelled { loadedVersion = version }
            }
    }

    @ViewBuilder private var content: some View {
        if header == nil, model.phase != .loaded {
            status
        } else {
            list
        }
    }

    @ViewBuilder private var status: some View {
        switch model.phase {
        case .loading:
            ProgressView("Loading \(copy.items)")
                .font(Theme.body)
                .foregroundStyle(Theme.textSecondary)
        case .failed(let error):
            ContentUnavailableView {
                Text(error.title(for: copy.items)).font(Theme.title)
            } description: {
                Text(error.advice).font(Theme.body)
            } actions: {
                if !error.isMissing { RetryButton { attempt += 1 } }
            }
        case .loaded:
            ContentUnavailableView {
                Text(copy.emptyTitle).font(Theme.title)
            } description: {
                Text(copy.emptyAdvice).font(Theme.body)
            } actions: {
                emptyActions()
            }
        }
    }

    private var list: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                if let header {
                    header
                    // Below a header there is no middle of the screen to sit in.
                    if model.phase != .loaded || model.items.isEmpty { status.padding(.vertical, 32) }
                }
                if let error = model.refreshError {
                    notice("Couldn't refresh. These \(copy.items) may be out of date. \(error.advice)")
                }
                ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                    if let title = section(item), index == 0 || title != section(model.items[index - 1]) {
                        ListHeading(title)
                    }
                    row(index, item).buttonStyle(.plain)
                    Rectangle().fill(Theme.border).frame(height: 1)
                }
                if model.next != nil { pagingFooter }
            }
        }
        .overlay {
            if header == nil, model.items.isEmpty { status }
        }
        .refreshable { await model.reload() }
    }

    @ViewBuilder private var pagingFooter: some View {
        if let error = model.pagingError {
            VStack(spacing: 12) {
                notice("Couldn't load more \(copy.items). \(error.advice)")
                RetryButton { model.retryNextPage() }
            }
            .padding(.vertical, 24)
        } else {
            ProgressView()
                .accessibilityLabel("Loading more \(copy.items)")
                .padding(24)
                .task(id: model.next) { await model.loadNextPage() }
        }
    }

    private func notice(_ text: String) -> some View {
        Text(text)
            .font(Theme.body)
            .foregroundStyle(Theme.warning)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The name of one part of a list.
struct ListHeading: View {
    private let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(Theme.title)
            .foregroundStyle(Theme.textSecondary)
            .padding(.horizontal, 16)
            .padding(.top, 24)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

struct RetryButton: View {
    let action: () -> Void

    var body: some View {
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
    /// The page was removed or never existed, so trying again won't help.
    var isMissing: Bool {
        if case .server(status: 404, _, _) = self { true } else { false }
    }

    /// `items` is lowercase and plural.
    func title(for items: String) -> String {
        if isMissing { return "Page unavailable" }
        if case .server(status: 403, _, _) = self { return "Not allowed" }
        return switch self {
        case .offline: "You're offline"
        case .signedOut: "You're signed out"
        case .rateLimited: "Too many requests"
        case .server, .invalidResponse: "\(items.prefix(1).uppercased() + items.dropFirst()) are unavailable"
        }
    }

    var advice: String {
        if isMissing { return "It was removed or is no longer public." }
        if case .server(status: 403, _, let code) = self {
            return code == "MFA_REQUIRED"
                ? "Turn on two-factor sign-in on clpr.tv, then try again." : "This account can't do that."
        }
        return switch self {
        case .offline: "Check your connection and try again."
        case .signedOut: "Sign in from the You tab and try again."
        case .rateLimited(let seconds?): "Try again in \(seconds) seconds."
        case .rateLimited(nil), .server, .invalidResponse: "Try again in a moment."
        }
    }
}
