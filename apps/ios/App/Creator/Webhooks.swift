import SwiftUI
import UniformTypeIdentifiers

struct Webhook: Decodable, Identifiable, Hashable, Sendable {
    let id: UUID
    var url: String
    var events: [String]
    var isActive: Bool
    var description: String?
    let createdAt: Date
    let lastDeliveryAt: Date?
    let targetType: String?

    var isDiscord: Bool { targetType == "discord" }
}

struct WebhookDelivery: Decodable, Identifiable, Sendable {
    let id: UUID
    let eventType: String
    let status: String
    let httpStatusCode: Int?
    let errorMessage: String?
    let attemptCount: Int
    let maxAttempts: Int
    let createdAt: Date
}

/// The events that can be sent, and the ones a Discord channel can take.
struct WebhookEvents: Decodable, Sendable {
    struct Meta: Decodable, Sendable { let discordEvents: [String]? }

    let data: [String]
    let meta: Meta?

    func choices(forDiscord isDiscord: Bool) -> [String] { isDiscord ? meta?.discordEvents ?? [] : data }
}

/// What the form sends. A field that is left out stays as it is.
struct WebhookChange: Encodable, Sendable {
    var url: String?
    var events: [String]?
    var isActive: Bool?
    var description: String?
    var targetType: String?
}

/// A new webhook. The secret that signs its requests comes this once.
struct NewWebhook: Decodable, Sendable {
    let data: Webhook
    let secret: String?
}

struct WebhookSecret: Decodable, Identifiable, Sendable {
    let secret: String
    var id: String { secret }
}

extension APIError {
    /// Why the API turned a webhook down, when it says so.
    var webhookRefusal: String? {
        switch self {
        case .server(status: 400, let message?, _): message
        case .rateLimited: "Too many tries for now. Try again in an hour."
        default: nil
        }
    }
}

extension APIClient {
    func webhooks() async throws -> [Webhook] {
        let found: ListEnvelope<Webhook> = try await get("webhooks")
        return found.data ?? []
    }

    func webhookEvents() async throws -> WebhookEvents {
        try await get("webhooks/events")
    }

    func createWebhook(_ change: WebhookChange) async throws -> NewWebhook {
        try await send(.post, "webhooks", body: change)
    }

    func change(_ webhook: Webhook, to change: WebhookChange) async throws {
        try await send(.patch, "webhooks/\(webhook.id.path)", body: change)
    }

    func delete(_ webhook: Webhook) async throws {
        try await send(.delete, "webhooks/\(webhook.id.path)")
    }

    func newSecret(for webhook: Webhook) async throws -> WebhookSecret {
        try await send(.post, "webhooks/\(webhook.id.path)/regenerate-secret")
    }

    func deliveries(of webhook: Webhook, page: Int) async throws -> Page<WebhookDelivery, Int> {
        // Not a ListEnvelope: its meta counts pages and has no has_next.
        let found: Envelope<[WebhookDelivery]?> = try await get(
            "webhooks/\(webhook.id.path)/deliveries", query: ["page": String(page), "limit": "20"]
        )
        return Page(items: found.data ?? [], next: found.data?.count == 20 ? page + 1 : nil)
    }
}

struct WebhooksView: View {
    let api: APIClient
    @State private var version = 0
    @State private var isAdding = false
    @State private var opened: Webhook?
    /// The secret of the webhook just made, shown once the form has closed.
    @State private var made: WebhookSecret?
    @State private var shown: WebhookSecret?

    private struct Contents: Sendable {
        var webhooks: [Webhook]
        let events: WebhookEvents
    }

    var body: some View {
        Loaded("webhooks", version: version) { [api] in
            async let webhooks = api.webhooks()
            async let events = api.webhookEvents()
            return try await Contents(webhooks: webhooks, events: events)
        } content: { $contents in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    note("For developers: clpr calls your server, or posts to a Discord channel, when something happens to clips.")
                    if contents.webhooks.isEmpty {
                        note("No webhooks yet.")
                    }
                    ForEach(contents.webhooks) { webhook in
                        Rectangle().fill(Theme.border).frame(height: 1)
                        Button { opened = webhook } label: {
                            LinkRow(title: webhook.url, detail: webhook.summary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .toolbar {
                Button("Add webhook", systemImage: "plus") { isAdding = true }
            }
            .sheet(isPresented: $isAdding, onDismiss: { (shown, made) = (made, nil) }) {
                NavigationStack {
                    WebhookForm(api: api, events: contents.events) { secret in
                        made = secret
                        version += 1
                    }
                }
            }
            .screen(item: $opened) { webhook in
                WebhookView(webhook: webhook, api: api, events: contents.events) { version += 1 }
            }
        }
        .navigationTitle("Webhooks")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $shown) { SecretSheet(secret: $0.secret) }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(Theme.body).foregroundStyle(Theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(16)
    }
}

extension Webhook {
    var summary: String {
        [isActive ? "Active" : "Paused", isDiscord ? "Discord" : nil, events.joined(separator: ", ")]
            .compactMap(\.self).joined(separator: " · ")
    }
}

private struct WebhookView: View {
    @State var webhook: Webhook
    let api: APIClient
    let events: WebhookEvents
    /// Tells the list to read itself again.
    let changed: () -> Void
    @State private var isEditing = false
    @State private var asksToDelete = false
    @State private var asksForSecret = false
    @State private var secret: WebhookSecret?
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        PagedList(
            ListCopy(
                items: "deliveries", emptyTitle: "No deliveries yet",
                emptyAdvice: "They show up here once something happens."
            ),
            header: AnyView(header),
            fetch: { [api, webhook] page in try await api.deliveries(of: webhook, page: page ?? 1) }
        ) { _, delivery in
            row(delivery)
        }
        .navigationTitle("Webhook")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Edit") { isEditing = true }
        }
        .sheet(isPresented: $isEditing) {
            NavigationStack {
                WebhookForm(api: api, events: events, webhook: webhook) { saved in
                    webhook = saved
                    changed()
                }
            }
        }
        .sheet(item: $secret) { SecretSheet(secret: $0.secret) }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(webhook.url).font(Theme.title).foregroundStyle(Theme.textPrimary).textSelection(.enabled)
                if let description = webhook.description?.nonEmpty {
                    Text(description).font(Theme.body).foregroundStyle(Theme.textPrimary)
                }
                Text(webhook.events.joined(separator: ", ")).font(Theme.body).foregroundStyle(Theme.textSecondary)
                    .accessibilityLabel(webhook.events.map(spoken).joined(separator: ", "))
                Text(dates).font(Theme.body).foregroundStyle(Theme.textSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Toggle("Active", isOn: Binding { webhook.isActive } set: { setActive($0) })
                .font(Theme.body)
                .tint(Theme.action)
            if !webhook.isDiscord {
                Button("New secret") { asksForSecret = true }
                    .buttonStyle(.secondary)
                    .confirmationDialog("Make a new secret?", isPresented: $asksForSecret, titleVisibility: .visible) {
                        Button("Make a new secret", role: .destructive) { makeSecret() }
                    } message: {
                        Text("The old one stops working right away.")
                    }
            }
            Button("Delete webhook", role: .destructive) { asksToDelete = true }
                .buttonStyle(.secondary)
                .confirmationDialog("Delete this webhook?", isPresented: $asksToDelete, titleVisibility: .visible) {
                    Button("Delete webhook", role: .destructive) { delete() }
                } message: {
                    Text("You can't undo this.")
                }
            Text("Deliveries").font(Theme.title).foregroundStyle(Theme.textPrimary)
                .accessibilityAddTraits(.isHeader)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var dates: String {
        let created = "Created \(webhook.createdAt.formatted(date: .abbreviated, time: .omitted))"
        let last = webhook.lastDeliveryAt.map { "last delivery \($0.formatted(date: .abbreviated, time: .shortened))" }
        return [created, last].compactMap(\.self).joined(separator: " · ")
    }

    private func row(_ delivery: WebhookDelivery) -> some View {
        let code = delivery.httpStatusCode.map { "HTTP \($0)" }
        let attempts = "attempt \(delivery.attemptCount) of \(delivery.maxAttempts)"
        return VStack(alignment: .leading, spacing: 4) {
            Text("\(delivery.eventType) · \(delivery.status.capitalized)")
                .font(Theme.title)
                .foregroundStyle(delivery.status == "failed" ? Theme.warning : Theme.textPrimary)
            Text(
                [delivery.createdAt.formatted(date: .abbreviated, time: .shortened), code, attempts]
                    .compactMap(\.self).joined(separator: " · ")
            )
            .font(Theme.body).foregroundStyle(Theme.textSecondary)
            if let message = delivery.errorMessage?.nonEmpty {
                Text(message).font(Theme.body).foregroundStyle(Theme.textSecondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func setActive(_ isActive: Bool) {
        webhook.isActive = isActive
        Task {
            do {
                try await api.change(webhook, to: WebhookChange(isActive: isActive))
                changed()
            } catch {
                webhook.isActive = !isActive
                session.show(error, "Couldn't update the webhook.")
            }
        }
    }

    private func makeSecret() {
        Task {
            do {
                secret = try await api.newSecret(for: webhook)
            } catch {
                let refusal = (error as? APIError)?.webhookRefusal
                if let refusal { session.show(refusal, isProblem: true) } else {
                    session.show(error, "Couldn't make a new secret.")
                }
            }
        }
    }

    private func delete() {
        Task {
            do {
                try await api.delete(webhook)
                changed()
                dismiss()
            } catch {
                session.show(error, "Couldn't delete the webhook.")
            }
        }
    }
}

/// Makes a webhook, or changes one.
private struct WebhookForm: View {
    let api: APIClient
    let events: WebhookEvents
    private let webhook: Webhook?
    private let done: @MainActor (WebhookChange) async throws -> Void
    @State private var isDiscord: Bool
    @State private var url: String
    @State private var description: String
    @State private var chosen: Set<String>

    /// A new webhook. `made` gets its secret, which a Discord webhook doesn't show.
    init(api: APIClient, events: WebhookEvents, made: @escaping @MainActor (WebhookSecret?) -> Void) {
        self.init(api: api, events: events, webhook: nil) { change in
            let new = try await api.createWebhook(change)
            made(change.targetType == "discord" ? nil : new.secret.map(WebhookSecret.init))
        }
    }

    init(api: APIClient, events: WebhookEvents, webhook: Webhook, saved: @escaping @MainActor (Webhook) -> Void) {
        self.init(api: api, events: events, webhook: Optional(webhook)) { change in
            try await api.change(webhook, to: change)
            var changed = webhook
            changed.url = change.url ?? webhook.url
            changed.events = change.events ?? webhook.events
            changed.description = change.description
            saved(changed)
        }
    }

    private init(
        api: APIClient, events: WebhookEvents, webhook: Webhook?,
        done: @escaping @MainActor (WebhookChange) async throws -> Void
    ) {
        self.api = api
        self.events = events
        self.webhook = webhook
        self.done = done
        _isDiscord = State(initialValue: webhook?.isDiscord ?? false)
        _url = State(initialValue: webhook?.url ?? "")
        _description = State(initialValue: webhook?.description ?? "")
        _chosen = State(initialValue: Set(webhook?.events ?? []))
    }

    var body: some View {
        let choices = events.choices(forDiscord: isDiscord)
        let picked = choices.filter(chosen.contains)
        let address = url.trimmed
        FormSheet(
            heading: webhook == nil ? "New webhook" : "Edit webhook",
            action: webhook == nil ? "Create" : "Save",
            failure: webhook == nil ? "Couldn't create the webhook." : "Couldn't save the webhook.",
            isComplete: !address.isEmpty && !picked.isEmpty,
            save: {
                try await done(WebhookChange(
                    url: address, events: picked, description: description.trimmed,
                    targetType: webhook == nil ? (isDiscord ? "discord" : "generic") : nil
                ))
            },
            explain: { $0.webhookRefusal }
        ) {
            if webhook == nil {
                Section {
                    Picker("Destination", selection: $isDiscord) {
                        Text("Your endpoint (signed JSON)").tag(false)
                        Text("Discord channel").tag(true)
                    }
                    .pickerStyle(.inline)
                }
            }
            Section {
                FormField(isDiscord ? "Discord webhook URL" : "Webhook URL", text: $url, limit: 2048)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                FormField("Description (optional)", text: $description, limit: 500, isLong: true)
            } footer: {
                if isDiscord {
                    FormNote("In Discord: channel settings, Integrations, Webhooks, Copy Webhook URL.")
                }
            }
            // A row, as the system's section headers don't follow large text.
            Section {
                Text("Events").font(Theme.title).foregroundStyle(Theme.textPrimary).accessibilityAddTraits(.isHeader)
                ForEach(choices, id: \.self) { event in
                    Toggle(event, isOn: Binding { chosen.contains(event) } set: { isOn in
                        if isOn { chosen.insert(event) } else { chosen.remove(event) }
                    })
                    .tint(Theme.action)
                    .accessibilityLabel(spoken(event))
                }
            }
        }
    }
}

/// An event's name read as words: "daily top clips" for "daily.top_clips".
private func spoken(_ event: String) -> String {
    event.replacing(".", with: " ").replacing("_", with: " ")
}

/// The secret that signs a webhook's requests. It can't be read again.
private struct SecretSheet: View {
    let secret: String
    @State private var isCopied = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Copy this secret now. It won't be shown again.")
                        .font(Theme.body).foregroundStyle(Theme.textPrimary)
                    Text(secret)
                        .font(.body.monospaced()).foregroundStyle(Theme.textPrimary)
                        .textSelection(.enabled)
                        .privacySensitive()
                    Button(isCopied ? "Copied" : "Copy secret") {
                        // Long enough to paste it on another device, then it leaves the clipboard.
                        UIPasteboard.general.setItems(
                            [[UTType.plainText.identifier: secret]],
                            options: [.expirationDate: Date.now.addingTimeInterval(600)]
                        )
                        isCopied = true
                    }
                    .buttonStyle(.primary)
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Theme.background)
            .navigationTitle("Webhook secret")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("I've saved it") { dismiss() } }
            }
        }
        .interactiveDismissDisabled()
    }
}
