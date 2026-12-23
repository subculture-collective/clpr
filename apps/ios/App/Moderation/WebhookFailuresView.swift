import SwiftUI

/// A webhook delivery that was given up on.
struct WebhookFailure: Decodable, Identifiable, Sendable {
    let id: UUID
    let eventType: String
    let payload: String
    let errorMessage: String
    let httpStatusCode: Int?
    let attemptCount: Int
    let movedToDlqAt: Date
    let replayedAt: Date?
    let replaySuccessful: Bool?

    var state: String {
        guard replayedAt != nil else { return "Pending" }
        return replaySuccessful == true ? "Replayed" : "Replay failed"
    }

    var detail: String {
        [state, attemptCount.counted("attempt"), httpStatusCode.map { "HTTP \($0)" }, movedToDlqAt.moderationText]
            .compactMap(\.self).joined(separator: " · ")
    }

    /// Indented when it's JSON.
    var readablePayload: String {
        guard let value = try? JSONSerialization.jsonObject(with: Data(payload.utf8), options: .fragmentsAllowed),
              let pretty = try? JSONSerialization.data(
                  withJSONObject: value, options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed, .withoutEscapingSlashes]
              )
        else { return payload }
        return String(decoding: pretty, as: UTF8.self)
    }
}

extension APIClient {
    private struct WebhookPage: Decodable {
        struct Pagination: Decodable {
            let page: Int
            let total: Int
            let totalPages: Int
        }

        let items: [WebhookFailure]?
        let pagination: Pagination
    }

    func webhookFailures(page: Int) async throws -> Page<WebhookFailure, Int> {
        let found: WebhookPage = try await get("admin/webhooks/dlq", query: ["page": String(page), "limit": "20"])
        let next = found.pagination.page < found.pagination.totalPages ? found.pagination.page + 1 : nil
        return Page(items: found.items ?? [], next: next)
    }

    func webhookFailureCount() async throws -> Int {
        let found: WebhookPage = try await get("admin/webhooks/dlq", query: ["page": "1", "limit": "1"])
        return found.pagination.total
    }
}

struct WebhookFailuresView: View {
    let api: APIClient
    @Environment(Session.self) private var session
    @State private var confirmation: Confirmation?
    @State private var shown: WebhookFailure?

    var body: some View {
        PagedList(
            ListCopy(
                items: "webhook failures", emptyTitle: "No failed deliveries",
                emptyAdvice: "All webhook deliveries are being processed."
            ),
            version: session.moderationVersion,
            fetch: { [api] (page: Int?) in try await api.webhookFailures(page: page ?? 1) }
        ) { _, failure in
            row(failure)
        }
        .navigationTitle("Webhook failures")
        .navigationBarTitleDisplayMode(.inline)
        .confirms($confirmation)
        .sheet(item: $shown) { failure in
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        FactRow("Event", failure.eventType)
                        Text(failure.readablePayload)
                            .font(Theme.data)
                            .foregroundStyle(Theme.textPrimary)
                            .textSelection(.enabled)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .background(Theme.background)
                .navigationTitle("Payload")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done") { shown = nil } }
            }
        }
    }

    private func row(_ failure: WebhookFailure) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(failure.eventType).font(Theme.title).foregroundStyle(Theme.textPrimary)
                Text(failure.detail).font(Theme.data).foregroundStyle(Theme.textTertiary)
                Text(failure.errorMessage).font(Theme.body).foregroundStyle(Theme.textSecondary)
            }
            .accessibilityElement(children: .combine)
            Button("View payload") { shown = failure }.buttonStyle(.secondary)
            ButtonRow {
                if failure.replaySuccessful != true {
                    Button("Replay") { confirmReplay(failure) }.buttonStyle(.primary)
                }
                Button("Delete") { confirmDelete(failure) }.buttonStyle(.secondary)
            }
        }
        .padding(16)
    }

    private func confirmReplay(_ failure: WebhookFailure) {
        confirmation = Confirmation(
            title: "Replay this delivery?", message: "The \(failure.eventType) event is sent to its subscriber again.",
            button: "Replay", isHarmful: false, failure: "The replay didn't go through."
        ) {
            do {
                try await api.send(.post, "admin/webhooks/dlq/\(failure.id.path)/replay")
            } catch {
                // The failure now says that a replay was tried.
                session.moderationVersion += 1
                throw error
            }
            session.show("Delivered.")
        }
    }

    private func confirmDelete(_ failure: WebhookFailure) {
        confirmation = Confirmation(
            title: "Delete this failure?",
            message: "The \(failure.eventType) event can't be replayed after this. You can't undo it.",
            button: "Delete", failure: "Couldn't delete it."
        ) {
            try await api.send(.delete, "admin/webhooks/dlq/\(failure.id.path)")
            session.show("Deleted.")
        }
    }
}
