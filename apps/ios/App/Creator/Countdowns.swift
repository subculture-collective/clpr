import SwiftUI

/// Whether clpr's countdowns use this person's clips.
struct CountdownControls: Decodable, Sendable {
    var excluded: Bool
    /// "admin" when clpr left the clips out on request.
    let exclusionSource: String?
    var featured: Bool

    var excludedByStaff: Bool { excluded && exclusionSource == "admin" }
}

/// A place that one of this person's clips took in a countdown.
struct Placement: Decodable, Identifiable, Sendable {
    struct Video: Decodable, Sendable {
        let youtubeVideoId: String
        let viewCount: Int?

        var viewsText: String { viewCount?.counted("view") ?? "views pending" }
    }

    let editionDate: String
    let seriesSlug: String
    let seriesName: String
    let position: Int
    let clipId: UUID
    let title: String
    let thumbnailUrl: URL?
    let countdown: Video?
    let short: Video?

    var id: String { "\(editionDate)/\(seriesSlug)/\(clipId)" }
    /// Enough to load the edition it placed in.
    var edition: CountdownEdition {
        CountdownEdition(editionDate: editionDate, seriesSlug: seriesSlug, seriesName: seriesName, size: 0, clips: [])
    }
}

extension APIClient {
    func countdownControls() async throws -> CountdownControls {
        let found: Envelope<CountdownControls> = try await get("users/me/countdowns")
        return found.data
    }

    func placements() async throws -> [Placement] {
        let found: ListEnvelope<Placement> = try await get("users/me/countdowns/placements")
        return found.data ?? []
    }

    func leaveOutOfCountdowns(_ excluded: Bool) async throws -> CountdownControls {
        let found: Envelope<CountdownControls> = try await send(
            .put, "users/me/countdowns/exclusion", body: ["excluded": excluded]
        )
        return found.data
    }

    func stopFeaturing() async throws -> CountdownControls {
        let found: Envelope<CountdownControls> = try await send(.delete, "users/me/countdowns/feature")
        return found.data
    }
}

struct MyCountdownsView: View {
    struct Contents: Sendable {
        var controls: CountdownControls
        let placements: [Placement]
    }

    private enum Question {
        case leaveOut, stopFeaturing
    }

    let api: APIClient
    @Environment(Session.self) private var session
    @State private var question: Question?

    var body: some View {
        Loaded("countdown settings") { [api] in
            async let controls = api.countdownControls()
            async let placements = api.placements()
            return Contents(controls: try await controls, placements: try await placements)
        } content: { $contents in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    settings($contents.controls)
                    placements(contents.placements)
                }
            }
        }
    }

    private func settings(_ controls: Binding<CountdownControls>) -> some View {
        let value = controls.wrappedValue
        return VStack(alignment: .leading, spacing: 12) {
            text("clpr's daily countdowns and Shorts on YouTube use public Twitch clips, each credited to its broadcaster.")
            Toggle(isOn: Binding { value.excluded } set: { if $0 { question = .leaveOut } else { leaveOut(false, controls) } }) {
                Text("Leave my clips out").font(Theme.title).foregroundStyle(Theme.textPrimary)
            }
            .tint(Theme.action)
            .disabled(value.excludedByStaff)
            text(value.excludedByStaff
                ? "Your clips are left out at your request. Contact us to change this."
                : "Keeps your clips out of new countdowns and off the countdown pages. Clips already in YouTube videos are removed, or the videos edited, within 7 days.")
            if value.featured {
                text("Your clips are featured: clpr downloads them through Twitch's official clip download API.")
                Button("Stop featuring my clips") { question = .stopFeaturing }.buttonStyle(.secondary)
            } else if !value.excluded {
                heading("Feature your clips")
                text("Connect your channel on clpr.tv and clpr downloads your clips through Twitch's official API, so they can rank in the daily countdowns and Shorts on YouTube. You see here where each clip placed and the views it got. Twitch asks you to allow “Manage clips”; you can stop at any time.")
                Link(destination: Website.settings) {
                    Text("Connect on clpr.tv")
                        .font(Theme.title)
                        .foregroundStyle(Theme.link)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .border(Theme.link)
                }
            }
        }
        .padding(16)
        .confirmationDialog(
            question == .stopFeaturing ? "Stop featuring your clips?" : "Leave your clips out?",
            isPresented: Binding { question != nil } set: { if !$0 { question = nil } },
            titleVisibility: .visible, presenting: question
        ) { question in
            switch question {
            case .leaveOut: Button("Leave my clips out", role: .destructive) { leaveOut(true, controls) }
            case .stopFeaturing: Button("Stop featuring", role: .destructive) { stopFeaturing(controls) }
            }
        } message: { question in
            switch question {
            case .leaveOut: Text("Clips already in YouTube videos are removed, or the videos edited, within 7 days.")
            case .stopFeaturing: Text("Clip packs made for you stop being available.")
            }
        }
    }

    @ViewBuilder private func placements(_ found: [Placement]) -> some View {
        heading("Your clips in countdowns").padding(.horizontal, 16).padding(.top, 12)
        if found.isEmpty {
            text("None of your clips has placed in a countdown yet.").padding(16)
        }
        ForEach(found) { placement in
            Rectangle().fill(Theme.border).frame(height: 1)
            NavigationLink {
                EditionView(edition: placement.edition, api: api)
            } label: {
                LinkRow(
                    title: placement.title,
                    detail: "#\(placement.position) · \(placement.seriesName) · \(placement.edition.day)",
                    image: .some(placement.thumbnailUrl)
                )
            }
            .buttonStyle(.plain)
            if let video = placement.countdown {
                videoLink("Countdown video · \(video.viewsText)", "https://www.youtube.com/watch?v=\(video.youtubeVideoId)")
            }
            if let video = placement.short {
                videoLink("Short · \(video.viewsText)", "https://www.youtube.com/shorts/\(video.youtubeVideoId)")
            }
        }
        if !found.isEmpty {
            text("View counts come from YouTube and update every few hours. Videos appear here once they are public.")
                .padding(16)
        }
    }

    @ViewBuilder private func videoLink(_ title: String, _ address: String) -> some View {
        if let url = URL(string: address) {
            Link(destination: url) {
                Text(title).font(Theme.body).foregroundStyle(Theme.link)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .padding(.horizontal, 16)
                    .contentShape(.rect)
            }
        }
    }

    private func leaveOut(_ excluded: Bool, _ controls: Binding<CountdownControls>) {
        let before = controls.wrappedValue
        controls.wrappedValue.excluded = excluded
        change(controls, back: before) { try await api.leaveOutOfCountdowns(excluded) }
    }

    private func stopFeaturing(_ controls: Binding<CountdownControls>) {
        change(controls, back: controls.wrappedValue) { try await api.stopFeaturing() }
    }

    private func change(
        _ controls: Binding<CountdownControls>, back before: CountdownControls,
        _ request: @escaping () async throws -> CountdownControls
    ) {
        Task {
            do {
                controls.wrappedValue = try await request()
            } catch {
                controls.wrappedValue = before
                session.show(error, "Couldn't save the change.")
            }
        }
    }

    private func heading(_ value: String) -> some View {
        Text(value).font(Theme.title).foregroundStyle(Theme.textPrimary).accessibilityAddTraits(.isHeader)
    }

    private func text(_ value: String) -> some View {
        Text(value).font(Theme.body).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// A countdown opened from a placement, which knows only its day and series.
private struct EditionView: View {
    let edition: CountdownEdition
    let api: APIClient

    var body: some View {
        Loaded("clips") { [api, edition] in
            try await api.countdown(edition)
        } content: { found in
            CountdownView(edition: found.wrappedValue, api: api)
        }
    }
}
