import SwiftUI
import UniformTypeIdentifiers

struct TwoStepView: View {
    let api: APIClient

    var body: some View {
        Loaded("two-step sign-in settings") { [api] in
            try await api.twoStep()
        } content: { found in
            TwoStepContent(api: api, found: found)
        }
        .navigationTitle("Two-step sign-in")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The key and codes live only here, so they are gone with the screen.
private struct TwoStepContent: View {
    let api: APIClient
    @Binding var found: TwoStep
    @Environment(Session.self) private var session
    @Environment(\.openURL) private var openURL
    /// Hides secrets from the app switcher.
    @Environment(\.scenePhase) private var scenePhase
    @State private var enrollment: MFAEnrollment?
    @State private var newCodes: [String]?
    /// Which step is waiting for the server, and what went wrong with which.
    @State private var working: String?
    @State private var problem: (step: String, text: String)?
    @State private var removing: TrustedDevice?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if found.status.enabled {
                    on
                } else if let enrollment {
                    setup(enrollment)
                } else {
                    off
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .redacted(reason: scenePhase == .active ? [] : .privacy)
    }

    @ViewBuilder private var off: some View {
        note("Signing in on a new device asks for a code from an authenticator app, as well as Twitch.")
        if found.status.required { warning("Your role requires it.") }
        problemText("start")
        // Nothing has changed until the code is confirmed, so there is nothing to read again.
        Button { run("start", thenReload: false) { enrollment = try await api.startTwoStep() } } label: {
            if working == "start" { ProgressView().accessibilityLabel("Starting") } else { Text("Turn on two-step sign-in") }
        }
        .buttonStyle(.primary)
        .disabled(working != nil)
    }

    @ViewBuilder private func setup(_ enrollment: MFAEnrollment) -> some View {
        SectionStep("1. Add the key to your authenticator app")
        Button("Open authenticator app") {
            guard let address = enrollment.authenticatorAddress(account: session.account?.username ?? "") else { return }
            openURL(address) { accepted in
                if !accepted {
                    session.show("No authenticator app opened. Copy the setup key into one instead.", isProblem: true)
                }
            }
        }
        .buttonStyle(.secondary)
        note("Or copy this setup key into it:")
        secret(enrollment.secret)
        Button("Copy setup key") { copy(enrollment.secret) }.buttonStyle(.secondary)
        note("Using another device for codes? Scan this.")
        qrCode(enrollment.qrCodeUrl)
        SectionStep("2. Save your backup codes")
        codes(enrollment.backupCodes)
        SectionStep("3. Enter the code from your app")
        form("confirm", "Turn on") { code in
            try await api.confirmTwoStep(code: code)
            self.enrollment = nil
        }
    }

    @ViewBuilder private var on: some View {
        let since = found.status.enrolledAt.map { " since \($0.formatted(date: .abbreviated, time: .omitted))" } ?? ""
        Text("Two-step sign-in is on\(since).").font(Theme.body).foregroundStyle(Theme.link)

        SectionStep("Backup codes")
        if let newCodes {
            codes(newCodes)
        } else {
            note("\(found.status.backupCodesRemaining) unused codes left. New codes replace all old ones.")
            form("codes", "Make new codes") { newCodes = try await api.newBackupCodes(code: $0) }
        }

        Divide()
        SectionStep("Trusted devices")
        if found.devices.isEmpty { note("None. You'll be asked for a code every time you sign in.") }
        ForEach(found.devices) { device in
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(device.deviceName.flatMap { $0.isEmpty ? nil : $0 } ?? "Unknown device")
                        .font(Theme.body)
                        .foregroundStyle(Theme.textPrimary)
                    Text("Trusted until \(device.expiresAt.formatted(date: .abbreviated, time: .omitted))")
                        .font(Theme.data)
                        .foregroundStyle(Theme.textTertiary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button { removing = device } label: {
                    Text("Remove").font(Theme.body).foregroundStyle(Theme.link).frame(minWidth: 64, minHeight: 44)
                }
            }
            problemText("remove \(device.id)")
        }
        .confirmationDialog(
            "Remove this trusted device?",
            isPresented: Binding { removing != nil } set: { if !$0 { removing = nil } },
            titleVisibility: .visible, presenting: removing
        ) { device in
            Button("Remove", role: .destructive) {
                run("remove \(device.id)") { try await api.removeTrustedDevice(device.id) }
            }
        } message: { _ in
            Text("It will need a code next time.")
        }

        Divide()
        SectionStep("Turn off two-step sign-in")
        if found.status.required {
            warning("Your role requires it. Turning it off blocks moderation and admin actions.")
        }
        form("off", "Turn off") {
            try await api.turnOffTwoStep(code: $0)
            newCodes = nil
        }
    }

    // MARK: Steps

    /// Runs one change, then reads where things stand.
    private func run(_ step: String, thenReload: Bool = true, _ change: @escaping @MainActor () async throws -> Void) {
        guard working == nil else { return }
        working = step
        problem = nil
        Task {
            defer { working = nil }
            do {
                try await change()
                if thenReload { found = try await api.twoStep() }
            } catch is CancellationError {
            } catch {
                problem = (step, (error as? APIError ?? .invalidResponse).twoStepProblem)
            }
        }
    }

    private func form(
        _ step: String, _ title: String, _ change: @escaping @MainActor (String) async throws -> Void
    ) -> some View {
        CodeForm(title: title, problem: problem?.step == step ? problem?.text : nil, isWorking: working == step) { code in
            run(step) { try await change(code) }
        }
    }

    // MARK: Pieces

    private func note(_ text: String) -> some View {
        Text(text).font(Theme.body).foregroundStyle(Theme.textSecondary)
    }

    private func warning(_ text: String) -> some View {
        Text(text).font(Theme.body).foregroundStyle(Theme.warning)
    }

    @ViewBuilder private func problemText(_ step: String) -> some View {
        if let problem, problem.step == step { warning(problem.text) }
    }

    /// Not selectable: iOS 26 counts selectable text as something to tap, and a line of it is
    /// too small for that. Each has a button that copies it.
    private func secret(_ text: String) -> some View {
        Text(text)
            .font(Theme.data)
            .foregroundStyle(Theme.textPrimary)
            .privacySensitive()
    }

    @ViewBuilder private func qrCode(_ address: String) -> some View {
        if let start = address.range(of: "base64,"),
           let data = Data(base64Encoded: String(address[start.upperBound...])),
           let image = UIImage(data: data) {
            Image(uiImage: image)
                .interpolation(.none)
                .resizable()
                .scaledToFit()
                .frame(width: 200, height: 200)
                .padding(8)
                .background(.white)
                .privacySensitive()
                .accessibilityLabel("QR code for your authenticator app")
        }
    }

    @ViewBuilder private func codes(_ codes: [String]) -> some View {
        note("Each code signs you in once if you lose your authenticator. They won't be shown again.")
        secret(codes.joined(separator: "\n"))
        Button("Copy backup codes") { copy(codes.joined(separator: "\n")) }.buttonStyle(.secondary)
    }

    /// Keeps the secret off other devices, and takes it off the clipboard again.
    private func copy(_ text: String) {
        UIPasteboard.general.setItems(
            [[UTType.plainText.identifier: text]],
            options: [.localOnly: true, .expirationDate: Date.now.addingTimeInterval(120)]
        )
        session.show("Copied.")
    }
}

private struct SectionStep: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(Theme.title).foregroundStyle(Theme.textPrimary).accessibilityAddTraits(.isHeader)
    }
}

/// Asks for the six digits, which a step needs before it happens.
private struct CodeForm: View {
    let title: String
    let problem: String?
    let isWorking: Bool
    let submit: (String) -> Void
    @State private var code = ""

    var body: some View {
        let prompt = "Code to \(title.lowercased())"
        let digits = code.filter(\.isNumber)
        TextField(prompt, text: $code, prompt: Theme.placeholder(prompt))
            .keyboardType(.numberPad)
            .textContentType(.oneTimeCode)
            .font(Theme.rank)
            .foregroundStyle(Theme.textPrimary)
            .padding(12)
            .background(Theme.surface)
            .accessibilityLabel(prompt)
        if let problem {
            Text(problem).font(Theme.body).foregroundStyle(Theme.warning)
        }
        Button {
            submit(digits)
            code = ""
        } label: {
            if isWorking { ProgressView().accessibilityLabel("Checking the code") } else { Text(title) }
        }
        .buttonStyle(.primary)
        .disabled(digits.count != 6 || isWorking)
    }
}
