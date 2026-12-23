import SwiftUI

struct FeedView: View {
    let api: APIClient

    var body: some View {
        NavigationStack {
            ClipList(
                showsRanks: true, emptyTitle: "No clips yet", emptyAdvice: "Pull down to check again.",
                fetch: { try await api.clips(page: $0) }
            )
            .navigationTitle("Hot clips")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink(value: SubmitRoute()) { Label("Submit a clip", systemImage: "plus") }
                }
            }
            .destinations(api: api)
        }
    }
}
