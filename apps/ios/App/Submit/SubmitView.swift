import PhotosUI
import SwiftUI

/// The way to the submit screen.
struct SubmitRoute: Hashable {}

struct SubmitView: View {
    @Environment(Session.self) private var session
    @State private var model: SubmitModel
    @State private var tagText = ""
    @State private var suggestions: [ClipTag] = []
    @State private var pickedItem: PhotosPickerItem?
    @State private var asksToClear = false
    @State private var recent: [Submission] = []
    /// Text another app sent here, until the form has taken it.
    @State private var shared: String?

    init(api: APIClient, shared: String? = nil) {
        _shared = State(initialValue: shared)
        _model = State(initialValue: SubmitModel(api: api))
    }

    var body: some View {
        Group {
            if !session.isSignedIn {
                SignInInvitation(
                    text: "Sign in to submit a clip. What you have typed stays on this device.",
                    purpose: "submit a clip"
                )
            } else if let sent = model.sent {
                result(sent)
            } else {
                form
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
        .onAppear {
            if let shared { model.take(shared: shared) }
            shared = nil
        }
        .alert(
            "Start over with the shared clip?",
            isPresented: Binding { model.offered != nil } set: { if !$0 { model.offered = nil } },
            presenting: model.offered
        ) { link in
            Button("Start over", role: .destructive) { model.startOver(with: link) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("What you typed about the other clip will be lost.")
        }
        .navigationTitle("Submit a clip")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        // Leaving would lose track of the upload, so it has to be cancelled first.
        .navigationBarBackButtonHidden(model.isSending && model.source == .video)
    }

    // A scroll view, not a Form: a Form drops rows that large text pushes off screen.
    private var form: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Picker("Source", selection: $model.source) {
                    Text("Link").tag(SubmitModel.Source.link)
                    Text("Video file").tag(SubmitModel.Source.video)
                }
                .pickerStyle(.segmented)
                .disabled(model.isSending)
                Group {
                    if model.source == .link {
                        linkFields
                        preview
                    } else {
                        videoFields
                    }
                    detailFields
                    if model.source == .link { tagFields }
                }
                .disabled(model.isSending)
                sendFields
                recentSubmissions
            }
            .font(Theme.body)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollDismissesKeyboard(.interactively)
        // The form works without them.
        .task { recent = (try? await session.api.recentSubmissions()) ?? [] }
        .task(id: model.draft.link) { await model.lookUp() }
        .task(id: tagText) { await suggestTags() }
        .onChange(of: pickedItem) { _, item in
            guard let item else { return }
            Task {
                await model.readVideo { try await item.loadTransferable(type: PickedVideo.self) }
                pickedItem = nil
            }
        }
    }

    /// The last five sent, with the way to the rest.
    @ViewBuilder private var recentSubmissions: some View {
        if !recent.isEmpty {
            Rectangle().fill(Theme.border).frame(height: 1)
            Text("Your recent submissions").font(Theme.title).foregroundStyle(Theme.textSecondary)
                .accessibilityAddTraits(.isHeader)
            ForEach(recent, id: \.id) { submission in
                VStack(alignment: .leading, spacing: 4) {
                    Text(submission.name).font(Theme.body).foregroundStyle(Theme.textPrimary)
                    Text("\(submission.statusText) · \(submission.createdAt.formatted(date: .abbreviated, time: .omitted))")
                        .font(Theme.data)
                        .foregroundStyle(Theme.textSecondary)
                }
                .accessibilityElement(children: .combine)
            }
            NavigationLink("My submissions", value: SubmissionsRoute()).buttonStyle(.secondary)
        }
    }

    @ViewBuilder private var linkFields: some View {
        TallField(prompt: "Clip link", text: $model.draft.link)
            .keyboardType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        help("A Twitch, Kick, TikTok or YouTube clip.")
        HStack(spacing: 16) {
            PasteButton(payloadType: String.self) { strings in
                if let text = strings.first { model.paste(text) }
            }
            Spacer()
            if !model.draft.isEmpty {
                Button { asksToClear = true } label: { Text("Clear").frame(minWidth: 44, minHeight: 44) }
                    .foregroundStyle(Theme.link)
                    .confirmationDialog("Clear this draft?", isPresented: $asksToClear, titleVisibility: .visible) {
                        Button("Clear draft", role: .destructive) { model.clear() }
                    }
            }
        }
    }

    @ViewBuilder private var preview: some View {
        switch model.check {
        case .none:
            EmptyView()
        case .unsupported:
            warning(ClipAddress.advice)
        case .checking:
            ProgressView("Checking the clip").frame(maxWidth: .infinity)
        case .noPreview(let message):
            warning(message)
        case .alreadyOnCLPR(let id):
            warning("This clip is already on clpr.")
            if let id {
                NavigationLink("Open that clip", value: SubmittedClip(id: id)).buttonStyle(.secondary)
            }
        case .found(let clip):
            VStack(alignment: .leading, spacing: 4) {
                if let thumbnail = clip.thumbnailUrl.nonBlank { Thumbnail(url: URL(string: thumbnail)) }
                Text(clip.title).font(Theme.title).foregroundStyle(Theme.textPrimary)
                Text([clip.streamerName.nonBlank, clip.gameName?.nonBlank].compactMap(\.self).joined(separator: " · "))
                    .foregroundStyle(Theme.textSecondary)
                Text(clip.viewCount == 1 ? "1 view" : "\(clip.viewCount.formatted(.number.notation(.compactName))) views")
                    .font(Theme.data)
                    .foregroundStyle(Theme.textTertiary)
            }
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder private var videoFields: some View {
        // The picker builds its label off the main actor, so the words are decided here.
        let title = model.video == nil ? "Choose a video" : "Choose another video"
        PhotosPicker(selection: $pickedItem, matching: .videos) { Text(title) }
            .buttonStyle(.secondary)
        if model.isReadingVideo {
            ProgressView("Getting the video")
        } else if let video = model.video {
            Text("\(video.file.lastPathComponent), \(video.size.formatted(.byteCount(style: .file)))")
                .foregroundStyle(Theme.textPrimary)
        }
        help("MP4, MOV or WebM, up to 10 minutes and 1 GB. A moderator checks every upload before it appears.")
    }

    @ViewBuilder private var detailFields: some View {
        TallField(prompt: "Title", text: $model.draft.title)
        if model.draft.titleIsTooShort {
            warning("Use at least 3 characters for the title, or leave it empty.")
        } else if model.source == .video {
            help("The title is optional. Without one, the file name is used.")
        } else {
            help("The title is optional. Leave it empty to keep the clip's own.")
        }
        Toggle("Mature content", isOn: $model.draft.isMature)
            .foregroundStyle(Theme.textPrimary)
            .tint(Theme.action)
            .frame(minHeight: 44)
        TallField(prompt: "Why is it worth watching? (optional)", text: $model.draft.reason)
    }

    @ViewBuilder private var tagFields: some View {
        Text("Tags")
            .font(Theme.title)
            .foregroundStyle(Theme.textPrimary)
            .accessibilityAddTraits(.isHeader)
        ForEach(model.draft.tags, id: \.self) { tag in
            HStack {
                Text(tag).foregroundStyle(Theme.textPrimary)
                Spacer()
                Button {
                    model.draft.tags.removeAll { $0 == tag }
                } label: {
                    Image(systemName: "xmark").frame(width: 44, height: 44)
                }
                .foregroundStyle(Theme.link)
                .accessibilityLabel("Remove tag \(tag)")
            }
        }
        if model.draft.tags.count < 10 {
            TallField(prompt: "Add a tag", text: $tagText) { add(tagText) }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            ForEach(suggestions.filter { !model.draft.tags.contains($0.slug) }) { tag in
                Button { add(tag.slug) } label: {
                    Text("Add \(tag.slug)").frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                .foregroundStyle(Theme.link)
            }
        }
        help("Up to 10. Letters, numbers and hyphens.")
    }

    @ViewBuilder private var sendFields: some View {
        if let problem = model.problem { warning(problem) }
        if model.isSending, model.source == .video {
            ProgressView(value: model.progress) {
                Text(model.progress < 1 ? "Uploading" : "Finishing")
            }
            help("Keep clpr open until this finishes.")
            Button("Cancel upload", role: .destructive) { model.cancelUpload() }
                .buttonStyle(.secondary)
        }
        Button {
            model.send()
        } label: {
            if model.isSending { ProgressView().accessibilityLabel("Submitting") } else { Text("Submit clip") }
        }
        .buttonStyle(.primary)
        .disabled(!model.canSubmit)
    }

    private func result(_ submission: Submission) -> some View {
        let isPublished = submission.status == "approved"
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Clip submitted")
                    .font(Theme.rank)
                    .foregroundStyle(Theme.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text(isPublished ? "It's published." : "A moderator will check it before it appears.")
                    .font(Theme.body)
                    .foregroundStyle(Theme.textSecondary)
                if isPublished, let clipID = submission.clipId {
                    NavigationLink("View clip", value: SubmittedClip(id: clipID)).buttonStyle(.secondary)
                }
                NavigationLink("My submissions", value: SubmissionsRoute()).buttonStyle(.secondary)
                Button("Submit another") { model.submitAnother() }.buttonStyle(.primary)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func warning(_ text: String) -> some View {
        Text(text).font(Theme.body).foregroundStyle(Theme.warning)
    }

    private func help(_ text: String) -> some View {
        Text(text).foregroundStyle(Theme.textSecondary)
    }

    private func add(_ tag: String) {
        model.draft.add(tag: tag)
        tagText = ""
    }

    private func suggestTags() async {
        suggestions = []
        guard let text = tagText.nonBlank else { return }
        do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
        suggestions = (try? await model.api.tags(matching: text, limit: 5)) ?? []
    }
}

/// A text field tall enough to tap. A one-line field is only as tall as its text, so this
/// one keeps room for two lines and treats Return as done.
private struct TallField: View {
    let prompt: String
    @Binding var text: String
    var onReturn: () -> Void = {}
    @FocusState private var isFocused: Bool

    var body: some View {
        // The system's own placeholder colour is too faint to read on this background.
        TextField(prompt, text: $text, prompt: Text(prompt).foregroundStyle(Theme.textTertiary), axis: .vertical)
            .lineLimit(2...6)
            .font(Theme.body)
            .foregroundStyle(Theme.textPrimary)
            .padding(12)
            .background(Theme.surface)
            // Without this, a field that has something typed in it has no name.
            .accessibilityLabel(prompt)
            .focused($isFocused)
            .submitLabel(.done)
            .onChange(of: text) { _, value in
                guard value.contains("\n") else { return }
                text = value.replacing("\n", with: "")
                isFocused = false
                onReturn()
            }
    }
}

/// A 16:9 picture, or an empty box when there is none.
struct Thumbnail: View {
    let url: URL?

    var body: some View {
        Theme.surface
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { Color.clear }
            }
            .clipped()
            .accessibilityHidden(true)
    }
}

/// What a screen that needs an account shows to someone without one.
struct SignInInvitation: View {
    let text: String
    /// Completes "Sign in to …".
    let purpose: String
    @Environment(Session.self) private var session

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(text).font(Theme.body).foregroundStyle(Theme.textSecondary)
                Button("Sign in with Twitch") { session.prompt = .init(purpose: purpose, action: nil) }
                    .buttonStyle(.primary)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
