import SwiftUI

/// Offered once, to someone new. Every choice is optional.
struct OnboardingView: View {
    let api: APIClient
    @Environment(\.dismiss) private var dismiss
    @State private var step = OnboardingStep.creators
    @State private var picks = OnboardingPicks()
    @State private var isSaving = false
    @State private var hasFailed = false

    private var next: OnboardingStep? { OnboardingStep(rawValue: step.rawValue + 1) }

    private var isFull: Bool { picks[step].count >= OnboardingPicks.mostPerStep }

    var body: some View {
        NavigationStack {
            Loaded("choices", load: { [api, step] in try await api.onboardingOptions(step) }) { options in
                choices(options.wrappedValue)
            }
            .id(step)
            .safeAreaInset(edge: .bottom, spacing: 0) { footer }
            .navigationTitle("Step \(step.rawValue + 1) of \(OnboardingStep.allCases.count)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Skip for now") { dismiss() }.disabled(isSaving)
                }
            }
        }
        .interactiveDismissDisabled(isSaving)
    }

    private func choices(_ options: [OnboardingOption]) -> some View {
        List {
            VStack(alignment: .leading, spacing: 4) {
                Text(step.title).font(Theme.title).accessibilityAddTraits(.isHeader)
                Text(step.detail).font(Theme.body).foregroundStyle(Theme.textSecondary)
            }
            if options.isEmpty {
                Text("No choices are available for this step. You can continue or skip for now.")
                    .font(Theme.body).foregroundStyle(Theme.textSecondary)
            }
            ForEach(options) { option in row(option) }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Theme.background)
    }

    private func row(_ option: OnboardingOption) -> some View {
        let isPicked = picks[step].contains(option.id)
        return Button {
            if isPicked { picks[step].removeAll { $0 == option.id } } else { picks[step].append(option.id) }
        } label: {
            HStack(spacing: 12) {
                if step == .creators { Thumbnail(url: option.picture).frame(width: 72) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(option.title).font(Theme.title).foregroundStyle(Theme.textPrimary)
                    if let detail = option.detail {
                        Text(detail).font(Theme.body).foregroundStyle(Theme.textSecondary)
                    }
                }
                Spacer()
                Image(systemName: isPicked ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isPicked ? Theme.action : Theme.textTertiary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isPicked ? .isSelected : [])
        .disabled(isSaving || (!isPicked && isFull))
    }

    private var footer: some View {
        VStack(spacing: 8) {
            if hasFailed {
                Text("That did not save. Your picks are still here, so try again.")
                    .font(Theme.body).foregroundStyle(Theme.warning)
            }
            Text(isFull ? "\(picks.count) selected. That's the most for this step." : "\(picks.count) selected")
                .font(Theme.data).foregroundStyle(Theme.textSecondary)
            HStack(spacing: 8) {
                if let previous = OnboardingStep(rawValue: step.rawValue - 1) {
                    Button("Back") { step = previous }.buttonStyle(.secondary).disabled(isSaving)
                }
                if let next {
                    Button("Continue") { step = next }.buttonStyle(.primary)
                } else {
                    Button(action: finish) {
                        if isSaving {
                            ProgressView().accessibilityLabel("Saving")
                        } else {
                            Text(picks.count == 0 ? "Browse clips" : "Build my feed")
                        }
                    }
                    .buttonStyle(.primary)
                    .disabled(isSaving)
                }
            }
        }
        .padding(16)
        .background(Theme.surface)
    }

    private func finish() {
        guard picks.count > 0 else { return dismiss() }
        isSaving = true
        hasFailed = false
        Task {
            do {
                try await api.completeOnboarding(picks)
                dismiss()
            } catch {
                hasFailed = true
            }
            isSaving = false
        }
    }
}
