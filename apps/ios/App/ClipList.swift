import SwiftUI

struct ClipList: View {
    var showsRanks = false
    let emptyTitle: String
    let emptyAdvice: String
    var version = 0
    var header: AnyView?
    var emptyActions: () -> AnyView = { AnyView(EmptyView()) }
    let fetch: @Sendable (Int) async throws -> ClipPage

    var body: some View {
        PagedList(
            ListCopy(items: "clips", emptyTitle: emptyTitle, emptyAdvice: emptyAdvice), version: version,
            header: header, emptyActions: emptyActions,
            fetch: { [fetch] in try await fetch($0 ?? 1) }
        ) { index, clip in
            NavigationLink(value: clip) { ClipRow(clip: clip, rank: showsRanks ? index + 1 : nil) }
                .contextMenu { ClipMenu(clip: clip) }
        }
    }
}
