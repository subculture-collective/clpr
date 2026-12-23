import SwiftUI

/// A form with its buttons in the title bar, which closes once `save` worked. When it didn't,
/// an alert says `failure` and what to do, or what `explain` makes of the error.
struct FormSheet<Fields: View>: View {
    let heading: String
    let action: String
    let failure: String
    let isComplete: Bool
    let save: @MainActor () async throws -> Void
    var explain: (APIError) -> String? = { _ in nil }
    @ViewBuilder let fields: Fields
    @State private var isSaving = false
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Group { fields }.listRowBackground(Theme.surface)
        }
        .themedForm()
        .navigationTitle(heading)
        .navigationBarTitleDisplayMode(.inline)
        .interactiveDismissDisabled(isSaving)
        .toolbar {
            // Leaving would hide how the save went.
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(isSaving) }
            ToolbarItem(placement: .confirmationAction) {
                if isSaving {
                    ProgressView().accessibilityLabel("Saving")
                } else {
                    Button(action) { submit() }.disabled(!isComplete)
                }
            }
        }
        .alert(failure, isPresented: Binding { problem != nil } set: { _ in problem = nil }, presenting: problem) { _ in
            Button("OK") {}
        } message: { Text($0) }
    }

    private func submit() {
        isSaving = true
        Task {
            do {
                try await save()
                dismiss()
            } catch {
                let error = error as? APIError ?? .invalidResponse
                problem = explain(error) ?? error.advice
            }
            isSaving = false
        }
    }
}

/// A line under a part of a form.
struct FormNote: View {
    private let text: String

    init(_ text: String) { self.text = text }

    var body: some View { Text(text).font(Theme.body).foregroundStyle(Theme.textSecondary) }
}
