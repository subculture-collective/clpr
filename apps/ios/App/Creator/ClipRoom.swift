import SwiftUI
import os

/// A streamer's room, where clips that chat posts wait to be played.
struct ClipRoom: Decodable, Sendable {
    let id: UUID
    let twitchChannel: String
    let approvalMode: String
    let isActive: Bool
    let submissionsOpen: Bool
    let submissionsCloseAt: Date?
    let lastListenerError: String?

    /// "Submissions open · 9:05".
    func submissions(at now: Date) -> String {
        guard isTaking(at: now) else { return "Submissions closed" }
        guard let closes = submissionsCloseAt else { return "Submissions open until closed" }
        let left = Int(closes.timeIntervalSince(now).rounded(.up))
        return "Submissions open · \(left / 60):\(String(format: "%02d", left % 60))"
    }

    func isTaking(at now: Date) -> Bool {
        submissionsOpen && (submissionsCloseAt.map { $0 > now } ?? true)
    }
}

struct RoomItem: Decodable, Identifiable, Sendable {
    let id: UUID
    /// Missing until clpr has imported the clip.
    let clip: Clip?
    let sourceUrl: String
    let sourceType: String
    let position: Int?
    let twitchUsername: String?
    let messageText: String?
    let skipReason: String?
    let detectedAt: Date

    var title: String { clip?.title ?? "Awaiting clip import" }

    /// "Twitch link · @viewer".
    var from: String {
        let source = sourceType == "twitch" ? "Twitch link" : "Clpr link"
        return [source, twitchUsername.map { "@\($0)" }].compactMap(\.self).joined(separator: " · ")
    }

    var skipped: String {
        switch skipReason {
        case "clip_not_imported": "Clpr could not import this clip."
        case "clip_unavailable": "This clip was removed or is not available."
        default: "This link could not be added."
        }
    }
}

struct RoomContents: Decodable, Sendable {
    var room: ClipRoom
    let pendingItems: [RoomItem]?
    let approvedItems: [RoomItem]?
    let skippedItems: [RoomItem]?
    let rejectedItems: [RoomItem]?

    var pending: [RoomItem] { pendingItems ?? [] }
    var skipped: [RoomItem] { skippedItems ?? [] }
    var rejected: [RoomItem] { rejectedItems ?? [] }
    /// In the order they play.
    var approved: [RoomItem] {
        (approvedItems ?? []).sorted { ($0.position ?? .max, $0.detectedAt) < ($1.position ?? .max, $1.detectedAt) }
    }
}

/// Whether Twitch lets clpr do what a room needs.
struct RoomAccess: Decodable, Sendable {
    let botAuthorized: Bool?
    let clipDownloadAuthorized: Bool?

    var canListen: Bool { botAuthorized == true && clipDownloadAuthorized == true }
}

extension APIError {
    /// Why the room refused, when it is something to say.
    var roomRefusal: String? {
        if case .rateLimited = self { return "Too many requests. Wait a minute, then try again." }
        guard case .server(_, let message, let code) = self else { return nil }
        switch code {
        case "TWITCH_CHANNEL_MISMATCH": return "You can only start the listener in your own Twitch channel."
        case "TWITCH_AUTH_REQUIRED": return "Connect your Twitch account before you start the listener."
        case "TWITCH_BOT_AUTH_REQUIRED": return "Authorize the clpr bot for your channel before you start the listener."
        case "TWITCH_CLIP_DOWNLOAD_AUTH_REQUIRED":
            return "Allow clpr to download your Twitch clips before you start the listener."
        case "TWITCH_BOT_NOT_CONFIGURED": return "The clpr Twitch bot is not set up on this server. Try again later."
        default: return message
        }
    }
}

extension APIClient {
    func clipRoom(_ channel: String) async throws -> RoomContents {
        let found: Envelope<RoomContents> = try await get("streamer-clip-rooms/\(channel)")
        return found.data
    }

    func roomAccess() async throws -> RoomAccess {
        try await get("twitch/auth/status")
    }

    func setListening(_ channel: String, _ listening: Bool) async throws {
        try await send(.post, "streamer-clip-rooms/\(channel)/\(listening ? "start" : "stop")")
    }

    /// `minutes` closes them by itself; without it they stay open.
    func setSubmissions(_ channel: String, open: Bool, minutes: Int? = nil) async throws {
        struct Body: Encodable, Sendable {
            let enabled: Bool
            let durationMinutes: Int?
        }
        try await send(.put, "streamer-clip-rooms/\(channel)/submissions", body: Body(enabled: open, durationMinutes: minutes))
    }

    /// Rejecting an approved clip takes it out; approving a rejected one brings it back.
    func decide(_ item: UUID, in room: UUID, approve: Bool) async throws {
        try await send(.post, "streamer-clip-rooms/\(room.path)/items/\(item.path)/\(approve ? "approve" : "reject")")
    }

    func order(_ items: [UUID], in room: UUID) async throws {
        try await send(.put, "streamer-clip-rooms/\(room.path)/items/order", body: ["item_ids": items.map(\.path)])
    }
}

struct ClipRoomView: View {
    let channel: String
    let api: APIClient
    @Environment(Session.self) private var session
    @Environment(\.scenePhase) private var phase
    @State private var contents: RoomContents?
    @State private var access: RoomAccess?
    @State private var error: APIError?
    @State private var link = LiveLink.connecting
    @State private var isWorking = false
    @State private var minutes = "10"
    @State private var editMode = EditMode.inactive

    private enum LiveLink: String {
        case connecting = "Connecting"
        case live = "Live sync"
        case issue = "Sync issue, refreshing now and then"
    }

    var body: some View {
        Group {
            if let contents {
                list(contents)
            } else if let error {
                ContentUnavailableView {
                    Text(error.title(for: "the clip room")).font(Theme.title)
                } description: {
                    Text(error.advice).font(Theme.body)
                } actions: {
                    RetryButton { Task { await load() } }
                }
            } else {
                ProgressView("Loading the clip room").font(Theme.body).foregroundStyle(Theme.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
        .navigationTitle("Clip room")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // The room on the website, for a computer that is on stream.
            ShareLink(item: Website.clipRoom(channel)) {
                Label("Share room link", systemImage: "square.and.arrow.up")
            }
            if (contents?.approved.count ?? 0) > 1 {
                Button(editMode.isEditing ? "Done" : "Reorder") {
                    withAnimation { editMode = editMode.isEditing ? .inactive : .active }
                }
            }
        }
        .task { await load() }
        // The socket closes in the background and when the screen goes away.
        .task(id: [contents?.room.id.uuidString ?? "", phase == .background ? "background" : "shown"]) {
            guard let room = contents?.room.id, phase != .background else { return }
            await follow(room)
        }
    }

    private func load() async {
        do {
            async let room = api.clipRoom(channel)
            async let access = try? api.roomAccess()
            contents = try await room
            self.access = await access
            error = nil
        } catch is CancellationError {
        } catch {
            if contents == nil { self.error = error as? APIError ?? .invalidResponse }
        }
    }

    /// Loads the room again whenever the server says something changed, and keeps
    /// loading while the connection is down.
    private func follow(_ room: UUID) async {
        var attempt = 0
        while !Task.isCancelled {
            link = .connecting
            if let socket = try? await api.webSocket("streamer-clip-rooms/\(room.path)/ws") {
                socket.resume()
                await withTaskCancellationHandler {
                    do {
                        try await socket.ping()
                        link = .live
                        attempt = 0
                        await load()
                        while true {
                            _ = try await socket.receive()
                            await load()
                        }
                    } catch {}
                } onCancel: {
                    socket.cancel(with: .goingAway, reason: nil)
                }
            }
            if Task.isCancelled { return }
            link = .issue
            try? await Task.sleep(for: .seconds(min(1 << min(attempt, 5), 30)))
            attempt += 1
            await load()
        }
    }

    /// Sends a change, then shows the room as the server has it.
    private func change(_ failure: String, _ request: @escaping @MainActor () async throws -> Void) {
        isWorking = true
        Task {
            do {
                try await request()
            } catch {
                let refusal = (error as? APIError)?.roomRefusal
                if let refusal { session.show(refusal, isProblem: true) } else { session.show(error, failure) }
            }
            await load()
            isWorking = false
        }
    }

    private func list(_ contents: RoomContents) -> some View {
        let room = contents.room
        return List {
            Section {
                status(room)
            }
            .listRowBackground(Theme.background)
            Section {
                submissions(room)
            } header: {
                heading("Viewer submissions")
            }
            .listRowBackground(Theme.background)
            Section {
                if contents.pending.isEmpty { note("No clips waiting for approval.") }
                ForEach(contents.pending) { item in
                    pending(item, room: room.id)
                }
            } header: {
                heading("Pending approvals (\(contents.pending.count))")
            } footer: {
                note("Clips caught from Twitch chat before they reach playback.")
            }
            .listRowBackground(Theme.background)
            approved(contents)
            if !contents.skipped.isEmpty {
                Section {
                    ForEach(contents.skipped) { item in
                        VStack(alignment: .leading, spacing: 4) {
                            details(item)
                            note(item.skipped)
                        }
                    }
                } header: {
                    heading("Skipped by listener")
                }
                .listRowBackground(Theme.background)
            }
            if !contents.rejected.isEmpty {
                Section {
                    ForEach(contents.rejected) { item in
                        VStack(alignment: .leading, spacing: 8) {
                            details(item)
                            Button("Restore") { decide(item, room: room.id, approve: true) }
                                .buttonStyle(.secondary)
                                .accessibilityLabel("Restore \(item.title)")
                        }
                    }
                } header: {
                    heading("Rejected")
                }
                .listRowBackground(Theme.background)
            }
        }
        .listStyle(.plain)
        .scrollDismissesKeyboard(.immediately)
        .themedForm()
        .environment(\.editMode, $editMode)
        .refreshable { await load() }
    }

    @ViewBuilder private func status(_ room: ClipRoom) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(room.isActive ? "Listener active" : "Listener stopped")
                .font(Theme.title)
                .foregroundStyle(Theme.textPrimary)
                .accessibilityAddTraits(.isHeader)
            note("@\(room.twitchChannel) · \(room.approvalMode == "auto" ? "Clips are approved automatically" : "You approve each clip")")
            note(link.rawValue)
        }
        .accessibilityElement(children: .combine)
        if let problem = room.lastListenerError, !problem.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("Listener issue").font(Theme.title).foregroundStyle(Theme.warning)
                note(problem)
            }
        }
        if let access, !access.canListen {
            VStack(alignment: .leading, spacing: 8) {
                note("Let clpr watch your Twitch chat. Twitch asks you to allow the bot, which only queues clip links that viewers post, and clip downloads. Do that once on clpr.tv.")
                Link(destination: Website.clipRoom(channel)) {
                    Text("Authorize on clpr.tv")
                        .font(Theme.title)
                        .foregroundStyle(Theme.link)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .border(Theme.link)
                }
            }
        }
        if room.isActive {
            Button("Stop listener") { listen(false) }.buttonStyle(.secondary).disabled(isWorking)
        } else {
            Button("Start listener") { listen(true) }
                .buttonStyle(.primary)
                .disabled(isWorking || access?.canListen != true)
        }
    }

    @ViewBuilder private func submissions(_ room: ClipRoom) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { time in
            let isOpen = room.isTaking(at: time.date)
            VStack(alignment: .leading, spacing: 8) {
                Text(room.submissions(at: time.date)).font(Theme.title).foregroundStyle(Theme.textPrimary)
                if !room.isActive {
                    note("Start the listener first.")
                } else if isOpen {
                    Button("Close submissions") { submissions(open: false) }.buttonStyle(.secondary).disabled(isWorking)
                } else {
                    let length = Int(minutes).flatMap { (1...1440).contains($0) ? $0 : nil }
                    LabeledContent("Minutes") {
                        TextField("Minutes", text: $minutes)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .frame(minHeight: 44)
                    }
                    .font(Theme.body)
                    .foregroundStyle(Theme.textPrimary)
                    Button("Start timer") { submissions(open: true, minutes: length) }
                        .buttonStyle(.primary)
                        .disabled(isWorking || length == nil)
                    Button("Open until closed") { submissions(open: true) }.buttonStyle(.secondary).disabled(isWorking)
                }
            }
        }
    }

    private func pending(_ item: RoomItem, room: UUID) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            details(item)
            HStack(spacing: 12) {
                Button("Approve") { decide(item, room: room, approve: true) }
                    .buttonStyle(.primary)
                    .accessibilityLabel("Approve \(item.title)")
                Button("Reject") { decide(item, room: room, approve: false) }
                    .buttonStyle(.secondary)
                    .accessibilityLabel("Reject \(item.title)")
            }
        }
    }

    private func details(_ item: RoomItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(item.title).font(Theme.title).foregroundStyle(Theme.textPrimary)
            Text(item.from).font(Theme.data).foregroundStyle(Theme.textTertiary)
            if let message = item.messageText, !message.isEmpty { note(message) }
            if item.clip == nil, let url = URL(string: item.sourceUrl) {
                Link(item.sourceUrl, destination: url).font(Theme.body).foregroundStyle(Theme.link)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func approved(_ contents: RoomContents) -> some View {
        let items = contents.approved
        let clips = items.compactMap(\.clip)
        return Section {
            if items.isEmpty {
                note("Waiting for the first approved clip. Start the listener, then open submissions for as long as you want.")
            }
            ForEach(items) { item in
                Group {
                    if let clip = item.clip, let start = clips.firstIndex(where: { $0.id == clip.id }) {
                        NavigationLink(value: Playback(title: "Clip room", clips: clips, start: start)) {
                            LinkRow(title: item.title, detail: item.from, image: .some(clip.picture))
                        }
                        .navigationLinkIndicatorVisibility(.hidden)
                    } else {
                        details(item).padding(16)
                    }
                }
                .listRowInsets(.init())
                .swipeActions {
                    Button("Remove", role: .destructive) { decide(item, room: contents.room.id, approve: false) }
                }
            }
            .onMove { from, to in
                var moved = items
                moved.move(fromOffsets: from, toOffset: to)
                let ids = moved.map(\.id)
                change("Couldn't save the new order.") { try await api.order(ids, in: contents.room.id) }
            }
        } header: {
            heading("Approved (\(items.count))")
        }
        .listRowBackground(Theme.background)
    }

    private func listen(_ listening: Bool) {
        change("Couldn't \(listening ? "start" : "stop") the listener.") { try await api.setListening(channel, listening) }
    }

    private func submissions(open: Bool, minutes: Int? = nil) {
        change("Couldn't update submissions.") { try await api.setSubmissions(channel, open: open, minutes: minutes) }
    }

    private func decide(_ item: RoomItem, room: UUID, approve: Bool) {
        change("Couldn't \(approve ? "approve" : "reject") the clip.") {
            try await api.decide(item.id, in: room, approve: approve)
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(Theme.title).foregroundStyle(Theme.textPrimary).textCase(nil)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(Theme.body).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
    }
}

extension URLSessionWebSocketTask {
    /// Returns once the server has answered, which shows the connection is open.
    func ping() async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
            // URLSession can call the handler again when the connection drops.
            let answered = OSAllocatedUnfairLock(initialState: false)
            sendPing { error in
                guard !answered.withLock({ was in defer { was = true }; return was }) else { return }
                if let error { done.resume(throwing: error) } else { done.resume() }
            }
        }
    }
}
