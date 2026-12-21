import SwiftUI

struct ClipList: View {
    var showsRanks = false
    let emptyTitle: String
    let emptyAdvice: String
    let fetch: @Sendable (Int) async throws -> ClipPage

    var body: some View {
        PagedList(
            ListCopy(items: "clips", emptyTitle: emptyTitle, emptyAdvice: emptyAdvice),
            fetch: { [fetch] in try await fetch($0 ?? 1) }
        ) { index, clip in
            NavigationLink(value: clip) { ClipRow(clip: clip, rank: showsRanks ? index + 1 : nil) }
        }
    }
}
