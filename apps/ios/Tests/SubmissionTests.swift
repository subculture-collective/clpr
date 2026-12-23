import Foundation
import Testing
@testable import CLPR

private let submissionJSON = """
{"id": "00000000-0000-4000-8000-000000000021", "title": "A great play", "status": "pending", \
"broadcaster_name": "Fixture Channel", "tags": ["funny"], "created_at": "2026-12-23T00:29:44.460470075-06:00"}
"""

struct SubmissionTests {
    @Test(arguments: [
        ("https://clips.twitch.tv/Good-Clip_1?featured=false", "https://clips.twitch.tv/Good-Clip_1"),
        ("clips.twitch.tv/Slug", "https://clips.twitch.tv/Slug"),
        ("https://www.twitch.tv/channel/clip/Slug?t=1", "https://clips.twitch.tv/Slug"),
        ("https://m.twitch.tv/clip/Slug", "https://clips.twitch.tv/Slug"),
        ("https://youtu.be/abc", "https://youtu.be/abc"),
        ("https://www.youtube.com/shorts/abc", "https://www.youtube.com/shorts/abc"),
        ("kick.com/someone?clip=clip_1", "https://kick.com/someone?clip=clip_1"),
    ])
    func readsClipAddresses(typed: String, sent: String) {
        #expect(ClipAddress(typed)?.link == sent)
    }

    @Test(arguments: [
        "https://example.com/clip", "https://www.twitch.tv/channel", "https://clips.twitch.tv/embed",
        "https://nottwitch.tv/clip/Slug", "https://twitch.tv.example.com/x/clip/Slug", "clpr://submit",
        "https://youtube.com", "just words",
    ])
    func refusesOtherAddresses(_ typed: String) {
        #expect(ClipAddress(typed) == .unsupported)
    }

    @Test func treatsAnEmptyFieldAsNothing() {
        #expect(ClipAddress("  ") == nil)
    }

    @Test func makesTagsTheServerAccepts() {
        #expect(SubmissionDraft.tag("  Just Chatting! ") == "just-chatting")
        #expect(SubmissionDraft.tag("Pokémon -- GO") == "pokmon-go")
        #expect(SubmissionDraft.tag("x") == nil)
        #expect(SubmissionDraft.tag(String(repeating: "a", count: 80))?.count == 50)
        var draft = SubmissionDraft()
        for number in 0..<12 { draft.add(tag: "tag \(number)") }
        draft.add(tag: "Tag 1")
        #expect(draft.tags.count == 10)
    }

    @Test func fillsFromTwitchWithoutOverwritingWhatWasTyped() {
        let preview = ClipPreview(
            title: "From Twitch", streamerName: "S", gameName: "Just Chatting", viewCount: 1, duration: 10, thumbnailUrl: ""
        )
        var draft = SubmissionDraft()
        draft.fill(from: preview, link: "a")
        #expect(draft.title == "From Twitch")
        #expect(draft.tags == ["just-chatting"])
        draft.dropSuggestions(unlessFor: "b")
        #expect(draft.title.isEmpty && draft.tags.isEmpty)

        draft.title = "Mine"
        draft.tags = ["my-tag"]
        draft.fill(from: preview, link: "a")
        draft.dropSuggestions(unlessFor: nil)
        #expect(draft.title == "Mine")
        #expect(draft.tags == ["my-tag"])
    }

    @Test func keepsTheDraftUntilItIsEmpty() throws {
        let defaults = try #require(UserDefaults(suiteName: "SubmissionTests"))
        defer { defaults.removePersistentDomain(forName: "SubmissionTests") }
        let draft = SubmissionDraft(link: "https://clips.twitch.tv/A", title: "Title", tags: ["funny"], isMature: true)
        draft.save(in: defaults)
        #expect(SubmissionDraft.saved(in: defaults) == draft)
        SubmissionDraft().save(in: defaults)
        #expect(defaults.object(forKey: "submissionDraft") == nil)
    }

    @Test func asksForAShortTitleToBeLonger() {
        #expect(SubmissionDraft(title: "ab").titleIsTooShort)
        #expect(!SubmissionDraft(title: "  ").titleIsTooShort)
        #expect(!SubmissionDraft(title: "abc").titleIsTooShort)
    }

    @Test func saysWhatWentWrong() {
        let twitch = ClipAddress("clips.twitch.tv/A")
        func problem(_ status: Int, _ message: String?) -> String {
            APIError.server(status: status, message: message, code: nil).submissionProblem(for: twitch)
        }
        #expect(problem(400, "This clip is already pending review") == "This clip is already pending review.")
        #expect(problem(400, "unsupported source/platform") == ClipAddress.advice)
        #expect(problem(500, "Failed to submit clip").contains("may already be waiting"))
        #expect(problem(503, "Hosted uploads are not configured").contains("aren't available"))
        #expect(problem(503, nil).contains("temporarily unavailable"))
        #expect(APIError.rateLimited(retryAfter: 1_798_000_000).submissionProblem(for: twitch).contains("Try again after"))
        #expect(APIError.rateLimited(retryAfter: 30).submissionProblem(for: twitch) == "Too many tries. Wait a while and try again.")
    }

    @Test func readsASubmission() throws {
        let submission = try JSONDecoder.clpr.decode(Submission.self, from: Data(submissionJSON.utf8))
        #expect(submission.name == "A great play")
        #expect(submission.statusText == "Waiting for review")
        #expect(submission.clipId == nil)
    }

    @Test func writesAVideoIntoAForm() throws {
        let video = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).mov")
        try Data("frames".utf8).write(to: video)
        let form = try UploadForm(video: video, fields: [("custom_title", "A title")])
        defer {
            try? FileManager.default.removeItem(at: video)
            try? FileManager.default.removeItem(at: form.file)
        }
        let boundary = try #require(form.contentType.split(separator: "=").last)
        #expect(try String(contentsOf: form.file, encoding: .utf8) == """
        --\(boundary)\r
        Content-Disposition: form-data; name="custom_title"\r
        \r
        A title\r
        --\(boundary)\r
        Content-Disposition: form-data; name="file"; filename="\(video.lastPathComponent)"\r
        Content-Type: video/quicktime\r
        \r
        frames\r
        --\(boundary)--\r

        """)
    }
}

extension StubbedTests { @Suite @MainActor struct SubmitTests {
    @Test func sendsTheDraft() async throws {
        let api = client([.init(status: 201, body: #"{"submission": \#(submissionJSON)}"#)])
        let draft = SubmissionDraft(link: "ignored", title: " A great play ", tags: ["funny"], isMature: true, reason: " ")
        _ = try await api.submit(draft, link: "https://clips.twitch.tv/A")
        #expect(StubURLProtocol.requests.map(\.route) == ["POST submissions"])
        let sent = try #require(
            JSONSerialization.jsonObject(with: Data(StubURLProtocol.requests[0].body.utf8)) as? NSDictionary
        )
        #expect(sent == [
            "clip_url": "https://clips.twitch.tv/A", "custom_title": "A great play", "tags": ["funny"], "is_nsfw": true,
        ] as NSDictionary)
    }

    @Test func putsTheTotalsBeforeTheFirstPage() async throws {
        let api = client([
            .init(route: "GET submissions", status: 200, body: """
            {"data": [\(submissionJSON)], "meta": {"page": 1, "limit": 20, "total": 21, "total_pages": 2}}
            """),
            .init(route: "GET submissions/stats", status: 200, body: """
            {"data": {"total_submissions": 21, "approved_count": 1, "rejected_count": 0, "pending_count": 20, "approval_rate": 4.8}}
            """),
        ])
        let page = try await api.submissions(page: 1)
        #expect(page.items.map(\.id) == ["stats", "00000000-0000-4000-8000-000000000021"])
        #expect(page.next == 2)
    }

    @Test func saysAClipIsAlreadyThere() async {
        let api = client([
            .init(route: "GET submissions/check/A", status: 200, body: """
            {"exists": true, "can_be_claimed": false, "clip": {"id": "00000000-0000-4000-8000-000000000022"}}
            """),
            .init(route: "GET submissions/metadata", status: 502, body: #"{"error": "Twitch"}"#),
        ])
        let model = SubmitModel(api: api)
        model.draft = SubmissionDraft(link: "https://clips.twitch.tv/A")
        defer { model.clear() }
        await model.lookUp()
        #expect(model.check == .alreadyOnCLPR(UUID(uuidString: "00000000-0000-4000-8000-000000000022")))
        #expect(!model.canSubmit)
    }

    /// A link that is opened during an upload mustn't replace the screen that follows it.
    @Test func knowsThatAVideoIsUploading() async throws {
        let api = client([.init(status: 503, body: #"{"error": "Hosted uploads are not configured"}"#)])
        let session = Session(api: api)
        let model = SubmitModel(api: api)
        defer { model.clear() }
        session.submitting = model
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let video = PickedVideo(file: folder.appending(path: "clip.mov"), size: 6)
        defer { video.delete() }
        try Data("frames".utf8).write(to: video.file)
        model.source = .video
        await model.readVideo { video }
        #expect(!session.isUploading)

        model.send()
        #expect(session.isUploading)
        while model.isSending { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!session.isUploading)
        #expect(model.problem != nil)
    }

    @Test func takesTheAddressOutOfPastedText() {
        let model = SubmitModel(api: client([]))
        defer { model.clear() }
        model.paste("Watch this https://clips.twitch.tv/A so good")
        #expect(model.draft.link == "https://clips.twitch.tv/A")
    }

    @Test func asksBeforeASharedClipReplacesWhatWasTyped() {
        let model = SubmitModel(api: client([]))
        defer { model.clear() }
        var old = SubmissionDraft(link: "https://clips.twitch.tv/old")
        old.title = "From Twitch"
        old.suggestedTitle = "From Twitch"
        old.suggestedFor = old.link
        model.draft = old
        model.take(shared: "Look https://youtu.be/new")
        #expect(model.offered == nil)
        #expect(model.draft == SubmissionDraft(link: "https://youtu.be/new"))

        old.reason = "Because"
        model.draft = old
        model.take(shared: "https://youtu.be/new")
        #expect(model.offered == "https://youtu.be/new")
        #expect(model.draft == old)
        model.startOver(with: "https://youtu.be/new")
        #expect(model.draft == SubmissionDraft(link: "https://youtu.be/new"))
    }

    private func client(_ responses: [StubURLProtocol.Response]) -> APIClient {
        let configuration = URLSessionConfiguration.ephemeral
        StubURLProtocol.install(responses, in: configuration)
        return APIClient(baseURL: URL(string: "https://clpr.test/api/v1")!, session: URLSession(configuration: configuration))
    }
} }
