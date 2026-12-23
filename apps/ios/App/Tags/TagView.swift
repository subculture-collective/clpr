import SwiftUI

/// The clips that carry one tag, with the feed's sorts.
struct TagView: View {
    let tag: ClipTag
    let api: APIClient
    @State private var choice: FeedChoice

    init(tag: ClipTag, api: APIClient) {
        self.tag = tag
        self.api = api
        _choice = State(initialValue: FeedChoice(tag: .init(id: tag.slug, name: tag.label)))
    }

    var body: some View {
        VStack(spacing: 0) {
            SortBar(choice: $choice, sorts: FeedChoice.Sort.allCases) { EmptyView() }
            ClipPages(
                api: api, choice: choice,
                empty: ListCopy(items: "clips", emptyTitle: "No clips here", emptyAdvice: "Try another sort or a longer time.")
            )
        }
        .background(Theme.background)
        .navigationTitle(tag.label)
        .navigationBarTitleDisplayMode(.inline)
    }
}
