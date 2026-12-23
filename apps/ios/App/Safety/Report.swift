import SwiftUI

/// Something a person can report.
struct ReportTarget: Identifiable, Hashable {
    enum Kind: String { case clip, comment, user }
    let kind: Kind
    let id: UUID
}

enum ReportReason: String, CaseIterable, Identifiable {
    case spam, harassment, nsfw, violence, copyright, other

    var id: Self { self }
    var title: String { self == .nsfw ? "Mature content" : rawValue.capitalized }
}

extension APIClient {
    func report(_ target: ReportTarget, reason: ReportReason, details: String) async throws {
        var body = [
            "reportable_type": target.kind.rawValue, "reportable_id": target.id.path, "reason": reason.rawValue,
        ]
        if !details.isEmpty { body["description"] = details }
        try await send(.post, "reports", body: body)
    }
}

struct ReportSheet: View {
    let target: ReportTarget
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var reason = ReportReason.spam
    @State private var details = ""
    @State private var isSending = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Reason") {
                    Picker("Reason", selection: $reason) {
                        ForEach(ReportReason.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
                .listRowBackground(Theme.surface)
                Section("Additional details (optional)") {
                    TextField(
                        "What should we know?", text: $details, prompt: Theme.placeholder("What should we know?"),
                        axis: .vertical
                    )
                        .lineLimit(3...8)
                }
                .listRowBackground(Theme.surface)
                Section {
                    if let problem {
                        Text(problem).foregroundStyle(Theme.warning)
                    }
                    Button { Task { await send() } } label: {
                        if isSending { ProgressView().accessibilityLabel("Working") } else { Text("Send report") }
                    }
                    .buttonStyle(.primary)
                    .disabled(isSending)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }
            }
            .themedForm()
            .navigationTitle("Report \(target.kind.rawValue)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }

    private func send() async {
        isSending = true
        problem = nil
        defer { isSending = false }
        do {
            try await session.api.report(target, reason: reason, details: details.trimmed)
            dismiss()
            session.show("Report sent. Thank you.")
        } catch APIError.server(status: 409, _, _) {
            problem = "You already reported this."
        } catch is CancellationError {
        } catch {
            problem = "Couldn't send the report. \((error as? APIError ?? .invalidResponse).advice)"
        }
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
