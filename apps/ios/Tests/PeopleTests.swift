import Foundation
import Testing
@testable import CLPR

extension StubbedTests { @Suite @MainActor struct PeopleTests {
    private let note = UUID(uuidString: "00000000-0000-4000-8000-0000000000A1")!

    private func api(_ responses: [StubURLProtocol.Response]) -> APIClient {
        let configuration = URLSessionConfiguration.ephemeral
        StubURLProtocol.install(responses, in: configuration)
        return APIClient(baseURL: URL(string: "https://clpr.test/api/v1")!, session: URLSession(configuration: configuration))
    }

    private func item(_ link: String?) -> InboxItem {
        InboxItem(
            id: note, type: "reply", title: "Title", message: "", link: link, isRead: false, createdAt: .now,
            sourceDisplayName: nil
        )
    }

    @Test(arguments: [
        ("/clip/00000000-0000-4000-8000-000000000001", "clip"),
        ("/clips/00000000-0000-4000-8000-000000000001#comment-2", "clip"),
        ("/user/friend", "user friend"),
        ("/profile", "user viewer"),
        ("/submissions", "submissions"),
        ("/playlists/00000000-0000-4000-8000-000000000002", "playlist"),
        ("https://clpr.tv/clip/00000000-0000-4000-8000-000000000001?from=mail", "clip"),
        ("/docs", "web https://clpr.tv/docs"),
        ("https://example.com/a", "web https://example.com/a"),
        ("//example.com/a", "nowhere"),
        ("javascript:alert(1)", "nowhere"),
    ])
    func opensWhatANotificationIsAbout(link: String, expected: String) {
        let found = switch item(link).destination(ownUsername: "viewer") {
        case .screen(.clip): "clip"
        case .screen(.playlist): "playlist"
        case .screen(.user(let name)): "user \(name)"
        case .screen(.submissions): "submissions"
        case .screen: "another screen"
        case .web(let url): "web \(url.absoluteString)"
        case nil: "nowhere"
        }
        #expect(found == expected)
    }

    @Test(arguments: [
        ("https://clpr.tv/broadcaster/12345", AppLink.creator("12345")),
        ("https://clpr.tv/topics/funny-fails", .topic("funny-fails")),
        ("https://clpr.tv/category/funny-fails", .topic("funny-fails")),
        ("https://clpr.tv/tag/game%2Ffps-games", .tag("game/fps-games")),
        ("https://clpr.tv/tags/game/fps-games", .tag("game/fps-games")),
        ("https://clpr.tv/countdowns/2026-12-22/daily?x=1", .countdown(day: "2026-12-22", series: "daily")),
        ("https://clpr.tv/", nil),
        ("https://clpr.tv/clip/not-a-clip", nil),
        ("https://clpr.tv/broadcaster/me/stats", nil),
        ("https://clpr.tv.example.com/user/friend", nil),
        ("http://clpr.tv/user/friend", nil),
    ])
    func opensThePagesOfTheWebsiteThatTheAppHas(address: String, expected: AppLink?) throws {
        #expect(AppLink(try #require(URL(string: address))) == expected)
    }

    @Test(arguments: [
        ("https://clpr.tv/user/friend", AppLink.user("friend")),
        ("Look at this https://clpr.tv/user/friend", .user("friend")),
        ("Nice & loud: https://clips.twitch.tv/One-Two?x=1&y=2", .submit(shared: "Nice & loud: https://clips.twitch.tv/One-Two?x=1&y=2")),
        ("https://clpr.tv/about", .submit(shared: "https://clpr.tv/about")),
    ])
    func opensWhatTheShareSheetSent(text: String, expected: AppLink) throws {
        #expect(AppLink(try #require(SharedText.address(for: text))) == expected)
    }

    @Test func linksOnlyWebAddressesFromAProfile() {
        let links = SocialLinks(json: """
        {"website": "javascript:alert(1)", "twitch": "@friend", "youtube": "https://youtube.com/c/friend", "discord": "friend#1"}
        """).listed
        #expect(links.map(\.name) == ["Website", "Twitch", "YouTube", "Discord"])
        #expect(links.map { $0.url?.absoluteString } == [
            nil, "https://www.twitch.tv/friend", "https://youtube.com/c/friend", nil,
        ])
        #expect(SocialLinks(json: "not json").listed.isEmpty)
    }

    @Test func savesPreferencesWithEveryKeyItWasGiven() async throws {
        let api = api([
            .init(route: "GET notifications/preferences", status: 200,
                  body: #"{"email_digest": "daily", "email_enabled": false, "notify_replies": true}"#),
            .init(route: "PUT notifications/preferences", status: 200, body: "{}"),
        ])
        var preferences = try await api.notificationPreferences()
        preferences["email_enabled"] = .isOn(true)
        try await api.update(preferences)
        let sent = try #require(StubURLProtocol.requests.last?.body)
        #expect(try JSONDecoder().decode(NotificationPreferences.self, from: Data(sent.utf8)) == [
            "email_digest": .text("daily"), "email_enabled": .isOn(true), "notify_replies": .isOn(true),
        ])
    }

    @Test func pagesNotificationsAndProfileClips() async throws {
        let api = api([
            .init(route: "GET notifications", status: 200, body: #"{"notifications": null, "has_more": false}"#),
            .init(route: "GET users/\(note.path)/upvoted", status: 200, body: #"{"data": null}"#),
        ])
        let found = try await api.notifications(.unread, page: 2)
        #expect(found.items.isEmpty && found.next == nil)
        #expect(StubURLProtocol.lastURL?.query() == "filter=unread&limit=20&page=2")
        _ = try await api.clips(of: note, .upvoted, page: 1)
        #expect(StubURLProtocol.requests.last?.route == "GET users/\(note.path)/upvoted")
    }

    @Test func replacesTheProfileAndItsLinks() async throws {
        let api = api([.init(status: 200, body: "{}")])
        try await api.updateProfile(displayName: "Viewer", bio: "")
        #expect(StubURLProtocol.requests.last?.route == "PUT users/me/profile")
        #expect(StubURLProtocol.requests.last?.body.contains(#""display_name":"Viewer""#) == true)
        var links = SocialLinks()
        links.twitch = "viewer"
        try await api.updateSocialLinks(links)
        #expect(StubURLProtocol.requests.last?.body == #"{"twitch":"viewer"}"#)
    }
} }
