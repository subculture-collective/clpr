import SwiftUI

struct SyncStatus: Decodable, Sendable {
    let status: String
    let lastSyncAt: Date?
}

struct SyncResult: Decodable, Sendable {
    let clipsFetched: Int
    let clipsCreated: Int
    let clipsUpdated: Int
    let clipsSkipped: Int
    /// The API sends null when there were none.
    let errors: [String]?
    let durationMs: Int
}

extension APIClient {
    /// The server fetches from Twitch before it answers, which takes a while.
    func syncClips() async throws -> SyncResult {
        var request = URLRequest(url: baseURL.appending(path: "admin/sync/clips"))
        request.httpMethod = "POST"
        request.httpBody = Data("{}".utf8)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 300
        let data = try await authorized { [request] token in
            var request = request
            if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
            do {
                let (data, response) = try await session.data(for: request)
                return try Self.checked(data, response)
            } catch is URLError {
                throw APIError.offline
            }
        }
        guard let found = try? JSONDecoder.clpr.decode(SyncResult.self, from: data) else { throw APIError.invalidResponse }
        return found
    }
}

extension APIError {
    /// Whether the answer got lost on the way. The server finishes a sync that nobody waits for.
    var lostTheAnswer: Bool {
        switch self {
        case .offline, .invalidResponse: true
        case .server(let status, _, _): (502...504).contains(status) || (520...524).contains(status)
        default: false
        }
    }
}

struct SyncView: View {
    let api: APIClient
    @Environment(Session.self) private var session
    @State private var asksToSync = false
    @State private var isSyncing = false
    @State private var result: SyncResult?
    @State private var version = 0

    var body: some View {
        Loaded("sync controls", version: version, load: { [api] in
            let status: SyncStatus = try await api.get("admin/sync/status")
            return status
        }) { $status in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Fetch trending clips from Twitch now.").foregroundStyle(Theme.textSecondary)
                    FactRow("Status", status.status == "ready" ? "Ready" : "Never run")
                    FactRow("Last sync", status.lastSyncAt?.moderationText ?? "Never")
                    Button(isSyncing ? "Syncing" : "Sync now") { asksToSync = true }
                        .buttonStyle(.primary)
                        .disabled(isSyncing)
                    if let result { outcome(result) }
                }
                .font(Theme.body)
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .navigationTitle("Sync controls")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Sync clips now?", isPresented: $asksToSync) {
            Button("Sync") { sync() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This adds new clips from Twitch to clpr and updates the ones it has. It can take a few minutes.")
        }
    }

    @ViewBuilder private func outcome(_ result: SyncResult) -> some View {
        Text("Sync finished")
            .font(Theme.title)
            .foregroundStyle(Theme.textPrimary)
            .accessibilityAddTraits(.isHeader)
        FactRow("Fetched", result.clipsFetched.formatted())
        FactRow("Added", result.clipsCreated.formatted())
        FactRow("Updated", result.clipsUpdated.formatted())
        FactRow("Skipped", result.clipsSkipped.formatted())
        FactRow("Time taken", "\((Double(result.durationMs) / 1000).formatted(.number.precision(.fractionLength(1)))) seconds")
        if let errors = result.errors, !errors.isEmpty {
            FactRow("Errors", errors.prefix(10).joined(separator: "\n"))
        }
    }

    private func sync() {
        session.perform("moderate", failure: "The sync didn't finish.") {
            isSyncing = true
            defer { isSyncing = false }
            do {
                result = try await api.syncClips()
                version += 1
            } catch let error as APIError where error.lostTheAnswer {
                session.show(
                    "Lost touch with the server. The sync may still be running, so check back in a few minutes.",
                    isProblem: true
                )
            }
        }
    }
}
