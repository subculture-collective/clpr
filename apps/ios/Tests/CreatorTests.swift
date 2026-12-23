import Foundation
import Testing
@testable import CLPR

extension StubbedTests { @Suite @MainActor struct CreatorTests {
    private let clip = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!

    @Test func opensDashboardsToTheCreatorAndStaff() throws {
        func account(_ role: String, twitch: String?) -> Account {
            Account(id: UUID(), username: "someone", displayName: "Someone", role: role, accountType: nil, twitchId: twitch)
        }
        #expect(account("user", twitch: "42").manages("42"))
        #expect(!account("user", twitch: "42").manages("43"))
        #expect(account("moderator", twitch: nil).manages("43"))
        #expect(account("admin", twitch: nil).hasCreatorTools)
        #expect(!account("user", twitch: nil).hasCreatorTools)
        #expect(!account("user", twitch: "").hasCreatorTools)
        let decoded = try JSONDecoder.clpr.decode(Account.self, from: Data(
            #"{"id": "\#(clip.path)", "twitch_id": "42", "username": "a", "display_name": "A", "role": "user"}"#.utf8
        ))
        #expect(decoded.creatorID == "42")
    }

    @Test func managesClips() async throws {
        let detail = try #require(JSONSerialization.jsonObject(with: Data(fixture("clip-detail").utf8)) as? [String: Any])
        var stored = try #require(detail["data"] as? [String: Any])
        stored["is_hidden"] = true
        let list = try JSONSerialization.data(withJSONObject: ["data": [stored], "meta": ["has_next": true]])
        let api = client([
            .init(status: 200, body: String(decoding: list, as: UTF8.self)), .init(status: 200, body: "{}"),
        ])
        let page = try await api.clips(madeBy: "42", page: 2)
        #expect(page.items.map(\.isHidden) == [true])
        #expect(page.next == 3)
        #expect(StubURLProtocol.lastURL?.path == "/api/v1/creators/42/clips")
        try await api.rename(clip, to: "New title")
        try await api.setHidden(clip, false)
        #expect(StubURLProtocol.requests.dropFirst().map { "\($0.route) \($0.body)" } == [
            #"PUT clips/\#(clip.path)/metadata {"title":"New title"}"#,
            #"PUT clips/\#(clip.path)/visibility {"is_hidden":false}"#,
        ])
    }

    @Test func saysWhyAChangeWasRefused() {
        let removed = APIError.server(status: 409, message: "This clip was removed for a DMCA takedown.")
        #expect(removed.clipChangeRefusal(showing: true) == "This clip was removed for a DMCA takedown.")
        let forbidden = APIError.server(status: 403, message: nil)
        #expect(forbidden.clipChangeRefusal(showing: true) == "This clip can't be shown again.")
        #expect(forbidden.clipChangeRefusal() == "You don't have permission to change this clip.")
        #expect(APIError.rateLimited(retryAfter: 60).clipChangeRefusal()?.hasPrefix("You're making changes") == true)
        #expect(APIError.offline.clipChangeRefusal() == nil)
    }

    @Test func readsCountdownsAndChangesThem() async throws {
        let controls = #"{"broadcaster_id": "42", "excluded": true, "exclusion_source": "admin", "featured": false, "clip_download_authorized": false, "consent_text_version": "1"}"#
        let placement = #"{"edition_date": "2026-11-09", "series_slug": "overall", "series_name": "All of clpr", "position": 2, "clip_id": "\#(clip.path)", "title": "Mine", "short": {"youtube_video_id": "abc"}}"#
        let api = client([
            .init(route: "GET users/me/countdowns", status: 200, body: #"{"data": \#(controls)}"#),
            .init(route: "GET users/me/countdowns/placements", status: 200, body: #"{"data": [\#(placement)]}"#),
            .init(status: 200, body: #"{"data": \#(controls)}"#),
        ])
        #expect(try await api.countdownControls().excludedByStaff)
        let found = try await api.placements()
        #expect(found.first?.short?.viewsText == "views pending")
        #expect(found.first?.countdown == nil)
        _ = try await api.leaveOutOfCountdowns(false)
        _ = try await api.stopFeaturing()
        #expect(StubURLProtocol.requests.suffix(2).map { "\($0.route) \($0.body)" } == [
            #"PUT users/me/countdowns/exclusion {"excluded":false}"#, "DELETE users/me/countdowns/feature ",
        ])
    }

    @Test func saysWhatBecameOfAClipPack() async throws {
        func pack(_ status: String, _ extra: String = "") -> String {
            #"{"id": "\#(UUID().uuidString)", "week_start": "2026-11-09", "status": "\#(status)", "withdrawn": false\#(extra)}"#
        }
        let ready = pack("ready", #", "bytes": 2500000, "clip_count": 3, "download_url": "https://clpr.test/pack.zip""#)
        let withdrawn = ready.replacingOccurrences(of: #""withdrawn": false"#, with: #""withdrawn": true"#)
        let all = [ready, withdrawn, pack("building"), pack("expired"), pack("failed")].joined(separator: ",")
        let packs = try await client([.init(status: 200, body: #"{"data": [\#(all)]}"#)]).clipPacks()
        #expect(packs.map(\.week).first == "Week of Nov 9, 2026")
        #expect(packs[0].detail == "3 clips · 2.5 MB")
        #expect(packs.map { $0.download != nil } == [true, false, false, false, false])
        #expect(packs.dropFirst().map { $0.detail.prefix(8) } == ["No longe", "Being ma", "Expired ", "Could no"])
        #expect(try await client([.init(status: 200, body: #"{"data": null}"#)]).clipPacks().isEmpty)
    }

    @Test func readsAnalyticsBeforeASummaryExists() async throws {
        let detail = try #require(JSONSerialization.jsonObject(with: Data(fixture("clip-detail").utf8)) as? [String: Any])
        var ranked = try #require(detail["data"] as? [String: Any])
        ranked["views"] = 1
        ranked["engagement_rate"] = 0.0425
        let clips = try JSONSerialization.data(withJSONObject: ["clips": [ranked], "count": 1])
        let api = client([
            .init(route: "GET creators/Some%20Name/analytics/overview", status: 404, body: #"{"error": "creator analytics not found"}"#),
            .init(route: "GET creators/Some%20Name/analytics/clips", status: 200, body: String(decoding: clips, as: UTF8.self)),
            .init(route: "GET creators/Some%20Name/analytics/audience", status: 200, body: #"{"top_countries": [{"country": "DE", "view_count": 5, "percentage": 50}], "device_types": null, "total_views": 10}"#),
            .init(status: 200, body: #"{"data": [{"date": "2026-11-09T00:00:00Z", "value": 4}, {"date": "2026-11-10T00:00:00Z", "value": 9}]}"#),
        ])
        let report = try await api.creatorReport("Some Name", by: .votes, days: 7)
        #expect(report.overview == nil)
        #expect(report.clips.first?.detail == "1 view · 3 votes · 0 comments · 4.25% engagement")
        #expect(report.views.summary == "13 in total. Most on Nov 10: 9.")
        #expect(report.audience.topCountries?.first?.name == "Germany")
    }

    private func client(_ responses: [StubURLProtocol.Response]) -> APIClient {
        let configuration = URLSessionConfiguration.ephemeral
        StubURLProtocol.install(responses, in: configuration)
        return APIClient(baseURL: URL(string: "https://clpr.test/api/v1")!, session: URLSession(configuration: configuration))
    }
} }
