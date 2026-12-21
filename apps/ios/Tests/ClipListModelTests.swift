import Foundation
import Testing
@testable import CLPR

@MainActor
struct ClipListModelTests {
    @Test func appendsPagesWithoutRepeatingClips() async {
        let a = clip(), b = clip(), c = clip()
        let model = ClipListModel { $0 == 1 ? page([a, b], number: 1, hasNext: true) : page([b, c], number: 2) }
        await model.reload()
        #expect(model.nextPage == 2)
        await model.loadNextPage()
        #expect(model.clips == [a, b, c])
        #expect(model.nextPage == nil)
    }

    @Test func aFailedFirstLoadCanRecover() async {
        let script = Script([.failure(APIError.offline), .success(page([clip()], number: 1))])
        let model = ClipListModel { _ in try await script.next() }
        await model.reload()
        #expect(model.phase == .failed(.offline))
        await model.reload()
        #expect(model.phase == .loaded)
        #expect(model.clips.count == 1)
    }

    @Test func aFailedRefreshKeepsTheClips() async {
        let script = Script([.success(page([clip()], number: 1)), .failure(APIError.offline)])
        let model = ClipListModel { _ in try await script.next() }
        await model.reload()
        await model.reload()
        #expect(model.phase == .loaded)
        #expect(model.clips.count == 1)
        #expect(model.refreshError == .offline)
    }

    @Test func aFailedPageCanBeRetried() async {
        let a = clip(), b = clip()
        let script = Script([
            .success(page([a], number: 1, hasNext: true)),
            .failure(APIError.rateLimited(retryAfter: 5)),
            .success(page([b], number: 2)),
        ])
        let model = ClipListModel { _ in try await script.next() }
        await model.reload()
        await model.loadNextPage()
        #expect(model.pagingError == .rateLimited(retryAfter: 5))
        #expect(model.nextPage == 2)
        model.retryNextPage()
        await model.loadNextPage()
        #expect(model.clips == [a, b])
        #expect(model.pagingError == nil)
    }

    @Test func cancellationIsNotShownAsAnError() async {
        let model = ClipListModel { _ in throw CancellationError() }
        await model.reload()
        #expect(model.phase == .loading)
    }

    @Test func aPageRequestedBeforeAReloadIsDropped() async {
        let a = clip(), stale = clip(), fresh = clip()
        let gate = AsyncStream<Void>.makeStream()
        let started = AsyncStream<Void>.makeStream()
        let script = Script([.success(page([a], number: 1, hasNext: true)), .success(page([fresh], number: 1, hasNext: true))])
        let model = ClipListModel { number in
            guard number == 2 else { return try await script.next() }
            started.continuation.yield()
            for await _ in gate.stream { break }
            return page([stale], number: 2)
        }
        await model.reload()
        let paging = Task { await model.loadNextPage() }
        for await _ in started.stream { break }
        await model.reload()
        gate.continuation.yield()
        await paging.value
        #expect(model.clips == [fresh])
        #expect(model.nextPage == 2)
    }
}

private actor Script {
    private var results: [Result<ClipPage, any Error>]
    init(_ results: [Result<ClipPage, any Error>]) { self.results = results }
    func next() throws -> ClipPage { try results.removeFirst().get() }
}

private func clip() -> Clip {
    Clip(
        id: UUID(), twitchClipId: "Clip", twitchClipUrl: URL(string: "https://clips.twitch.tv/Clip")!,
        title: "Clip", creatorName: "Creator", broadcasterName: "Channel", gameName: nil, thumbnailUrl: nil,
        duration: nil, viewCount: 1, voteScore: 0, createdAt: .now, isNsfw: false,
        transcriptSnippet: nil
    )
}

private func page(_ clips: [Clip], number: Int, hasNext: Bool = false) -> ClipPage {
    ClipPage(data: clips, meta: .init(page: number, hasNext: hasNext))
}
