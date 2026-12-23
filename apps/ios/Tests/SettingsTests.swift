import Foundation
import Testing
@testable import CLPR

extension StubbedTests { @Suite struct SettingsTests {
    @Test func hasNoStatisticsUntilTheServerRecordsSome() async throws {
        let api = client([.init(status: 404, body: #"{"error": "user statistics not found"}"#)])
        let found = try await api.statistics()
        #expect(found == nil)
    }

    @Test func readsAnAccountWithNothingRecorded() async throws {
        let api = client([
            .init(route: "GET auth/mfa/status", status: 200, body: """
            {"enabled": true, "backup_codes_remaining": 10, "required": false}
            """),
            .init(route: "GET auth/mfa/trusted-devices", status: 200, body: #"{"devices": null}"#),
            .init(route: "GET recommendations/preferences", status: 200, body: """
            {"preferred_topics": null, "preferred_tags": null, "onboarding_completed": false}
            """),
        ])
        #expect(try await api.twoStep().devices.isEmpty)
        #expect(try await api.interests().preferredTopics == nil)
    }

    @Test func savesPrivacyTheWayTheServerReadsIt() async throws {
        let api = client([.init(status: 200, body: "{}")])
        try await api.save(PrivacySettings(profileVisibility: "private", showKarmaPublicly: false))
        #expect(try sent(0) == ["profile_visibility": "private", "show_karma_publicly": false] as NSDictionary)
    }

    @Test func followsChosenCreatorsBeforeFinishingOnboarding() async throws {
        let api = client([.init(status: 200, body: "{}")])
        try await api.finishOnboarding(creators: ["42"], topics: [], tags: ["t1"])
        #expect(StubURLProtocol.requests.map(\.route) == [
            "POST broadcasters/42/follow", "POST recommendations/onboarding",
        ])
        #expect(try sent(1) == ["followed_creators": ["42"], "preferred_topics": [], "preferred_tags": ["t1"]] as NSDictionary)
    }

    @Test func opensAnAuthenticatorApp() {
        let enrollment = MFAEnrollment(secret: "ABC234", qrCodeUrl: "", backupCodes: [])
        #expect(enrollment.authenticatorAddress(account: "a viewer")?.absoluteString
            == "otpauth://totp/Clipper:a%20viewer?secret=ABC234&issuer=Clipper")
    }

    @Test func saysWhyACodeDidNotWork() {
        #expect(APIError.server(status: 400, message: "Invalid MFA code", code: nil).twoStepProblem.contains("isn't right"))
        #expect(APIError.rateLimited(retryAfter: nil).twoStepProblem.hasPrefix("Too many tries."))
    }

    @Test func offersWhatIsAlreadyChosen() throws {
        let tags = try (1...30).map {
            try JSONDecoder.clpr.decode(ClipTag.self, from: Data(#"{"id": "\#(UUID().path)", "name": "Tag \#($0)", "slug": "tag-\#($0)"}"#.utf8))
        }
        let offered = tags.toChoose(chosen: [tags[1].id.path, tags[28].id.path, UUID().path])
        #expect(offered.map(\.slug) == (1...24).map { "tag-\($0)" } + ["tag-29"])
    }

    private func client(_ responses: [StubURLProtocol.Response]) -> APIClient {
        let configuration = URLSessionConfiguration.ephemeral
        StubURLProtocol.install(responses, in: configuration)
        return APIClient(baseURL: URL(string: "https://clpr.test/api/v1")!, session: URLSession(configuration: configuration))
    }

    private func sent(_ index: Int) throws -> NSDictionary {
        try #require(
            JSONSerialization.jsonObject(with: Data(StubURLProtocol.requests[index].body.utf8)) as? NSDictionary
        )
    }
} }
