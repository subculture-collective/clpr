import Foundation
import Observation

@MainActor
@Observable
final class SubmitModel {
    enum Source: Hashable { case link, video }

    /// What is known about the clip at the address.
    enum Check: Equatable {
        case none
        case unsupported
        case checking
        case found(ClipPreview)
        case alreadyOnCLPR(UUID?)
        case noPreview(String)
    }

    /// The server's default limit for an uploaded video.
    static let largestVideo = 1 << 30

    var source = Source.link { didSet { problem = nil } }
    var draft = SubmissionDraft.saved() {
        didSet {
            guard draft != oldValue else { return }
            draft.save()
            if draft.link != oldValue.link { problem = nil }
        }
    }
    private(set) var check = Check.none
    private(set) var video: PickedVideo?
    private(set) var isReadingVideo = false
    private(set) var problem: String?
    /// The submission that was just made.
    private(set) var sent: Submission?
    private(set) var isSending = false
    /// How much of the video has been sent, from 0 to 1.
    private(set) var progress = 0.0
    private var sending: Task<Void, Never>?
    /// An address another app shared, while the draft still says something about another clip.
    var offered: String?
    let api: APIClient

    init(api: APIClient) {
        self.api = api
    }

    /// Leaving the screen now would lose track of the upload.
    var isUploading: Bool { isSending && source == .video }
    var address: ClipAddress? { ClipAddress(draft.link) }

    var canSubmit: Bool {
        guard !isSending, !draft.titleIsTooShort else { return false }
        if source == .video { return video != nil }
        if case .alreadyOnCLPR = check { return false }
        return address?.link != nil
    }

    /// Checks the address once it has stopped changing.
    func lookUp() async {
        check = .none
        draft.dropSuggestions(unlessFor: address?.link)
        do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
        switch address {
        case nil, .external: return
        case .unsupported: check = .unsupported
        case .twitch(let slug): await lookUp(slug, link: "https://clips.twitch.tv/\(slug)")
        }
    }

    private func lookUp(_ slug: String, link: String) async {
        check = .checking
        async let status = api.status(ofTwitchClip: slug)
        async let preview = api.preview(of: link)
        // If this check fails, submitting still refuses a clip that is already there.
        let found = try? await status
        if let found, found.exists, !found.canBeClaimed {
            check = .alreadyOnCLPR(found.clip?.id)
            return
        }
        do {
            let preview = try await preview
            draft.fill(from: preview, link: link)
            check = .found(preview)
        } catch is CancellationError {
        } catch APIError.server(status: 400, let message?, _) {
            check = .noPreview(message)
        } catch {
            guard !Task.isCancelled else { return }
            check = .noPreview("Couldn't load a preview. You can still submit the clip.")
        }
    }

    /// Takes the address out of pasted text, which may say more than the address.
    func paste(_ text: String) {
        draft.link = text.firstLink
    }

    /// Starts over with the address in text from another app. It asks first if that would lose something typed.
    func take(shared text: String) {
        source = .link
        let link = text.firstLink
        guard link != draft.link else { return }
        if draft.saysMore { offered = link } else { startOver(with: link) }
    }

    func startOver(with link: String) {
        draft = SubmissionDraft(link: link)
    }

    func clear() {
        draft = SubmissionDraft()
        problem = nil
    }

    func readVideo(_ load: () async throws -> PickedVideo?) async {
        problem = nil
        isReadingVideo = true
        defer { isReadingVideo = false }
        video?.delete()
        video = nil
        guard let found = try? await load() else {
            problem = "Couldn't read that video. Choose it again."
            return
        }
        if found.size > Self.largestVideo {
            found.delete()
            problem = "That video is larger than 1 GB. Choose a smaller one."
        } else {
            video = found
        }
    }

    func send() {
        guard canSubmit else { return }
        problem = nil
        isSending = true
        progress = 0
        let draft = draft
        let video = source == .video ? video : nil
        let address = video == nil ? address : nil
        sending = Task {
            defer { isSending = false }
            do {
                if let video {
                    sent = try await upload(video, draft)
                    video.delete()
                    self.video = nil
                } else if let link = address?.link {
                    sent = try await api.submit(draft, link: link)
                }
                self.draft = SubmissionDraft()
                check = .none
            } catch is CancellationError {
            } catch let error as APIError {
                problem = error.submissionProblem(for: address)
            } catch {
                problem = "Couldn't read the video. Choose it again."
            }
        }
    }

    func cancelUpload() {
        sending?.cancel()
    }

    func submitAnother() {
        sent = nil
    }

    private func upload(_ video: PickedVideo, _ draft: SubmissionDraft) async throws -> Submission {
        var fields = [("is_nsfw", String(draft.isMature))]
        if let title = draft.title.nonBlank { fields.append(("custom_title", title)) }
        if let reason = draft.reason.nonBlank { fields.append(("submission_reason", reason)) }
        // Writing the form copies the whole video, so it stays off the main thread.
        let form = try await Task.detached { [fields] in try UploadForm(video: video.file, fields: fields) }.value
        defer { try? FileManager.default.removeItem(at: form.file) }
        try Task.checkCancellation()
        return try await api.upload(form) { value in
            Task { @MainActor in self.progress = value }
        }
    }
}
