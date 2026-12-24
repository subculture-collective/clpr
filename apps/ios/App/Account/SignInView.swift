import AuthenticationServices
import SwiftUI

struct SignInView: View {
    let purpose: String?
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.webAuthenticationSession) private var browser
    @State private var challenge: MFAChallenge?
    @State private var code = ""
    @State private var problem: String?
    @State private var isWorking = false
    #if DEBUG
    @State private var embedded: EmbeddedSignIn?
    @State private var testAccount = "mobile-viewer"
    #endif

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let challenge { codeStep(challenge) } else { twitchStep }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Theme.background)
            .navigationTitle(challenge == nil ? "Sign in" : "Enter your code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.tint(Theme.textPrimary)
                }
            }
        }
        .tint(Theme.link)
        .interactiveDismissDisabled(isWorking)
        #if DEBUG
        .sheet(item: $embedded) { signIn in
            EmbeddedSignInView(signIn: signIn)
                .ignoresSafeArea(edges: .bottom)
                .onDisappear { signIn.finish(.failure(SignInError.cancelled)) }
        }
        #endif
    }

    @ViewBuilder private var twitchStep: some View {
        Text(purpose.map { "Sign in to \($0)." } ?? "Sign in to vote, comment, and keep clips and playlists.")
            .font(Theme.title)
            .foregroundStyle(Theme.textPrimary)
        Text("clpr uses your Twitch account. It receives your Twitch name, picture and email address, and never your password.")
            .font(Theme.body)
            .foregroundStyle(Theme.textSecondary)
        problemText
        Button { attempt { try await signInWithTwitch() } } label: {
            if isWorking { ProgressView().accessibilityLabel("Signing in") } else { Text("Continue with Twitch") }
        }
        .buttonStyle(.primary)
        .disabled(isWorking)
        Text("By continuing, you agree to our terms and privacy policy.")
            .font(Theme.body)
            .foregroundStyle(Theme.textSecondary)
        HStack(spacing: 24) {
            Link(destination: Website.terms) { Text("Terms").frame(minWidth: 44, minHeight: 44, alignment: .leading) }
            Link(destination: Website.privacy) { Text("Privacy policy").frame(minHeight: 44) }
        }
        .font(Theme.body)
        .foregroundStyle(Theme.link)
        #if DEBUG
        if session.api.baseURL.host() != TwitchSignIn.callbackHost {
            TextField("Test account", text: $testAccount)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(12)
                .background(Theme.surface)
            Button("Use a test account") {
                attempt { try await session.signIn(with: session.api.signIn(asTestAccount: testAccount)) }
            }
            .buttonStyle(.secondary)
            .disabled(isWorking)
        }
        #endif
    }

    @ViewBuilder private func codeStep(_ challenge: MFAChallenge) -> some View {
        Text("Type the 6-digit code from your authenticator app, or one of your backup codes.")
            .font(Theme.body)
            .foregroundStyle(Theme.textSecondary)
        TextField("Code", text: $code, prompt: Theme.placeholder("Code"))
            .textContentType(.oneTimeCode)
            .textInputAutocapitalization(.characters)
            .autocorrectionDisabled()
            .font(Theme.rank)
            .foregroundStyle(Theme.textPrimary)
            .padding(12)
            .background(Theme.surface)
            .submitLabel(.go)
            .onSubmit { verify(challenge) }
        problemText
        Button { verify(challenge) } label: {
            if isWorking { ProgressView().accessibilityLabel("Checking the code") } else { Text("Sign in") }
        }
        .buttonStyle(.primary)
        .disabled(isWorking || code.trimmingCharacters(in: .whitespaces).count < 6)
    }

    @ViewBuilder private var problemText: some View {
        if let problem {
            Text(problem).font(Theme.body).foregroundStyle(Theme.warning)
        }
    }

    private func signInWithTwitch() async throws {
        let twitch = TwitchSignIn()
        let callback = try await openTwitch(twitch)
        switch try await session.api.finishSignIn(twitch, code: twitch.code(from: callback)) {
        case .signedIn(let tokens): try await finish(tokens)
        case .needsCode(let found): challenge = found
        }
    }

    private func openTwitch(_ twitch: TwitchSignIn) async throws -> URL {
        let url = twitch.url(for: session.api.baseURL)
        #if DEBUG
        if StubURLProtocol.isRequested {
            return URL(string: "https://clpr.tv/app/signed-in?code=stub&state=\(twitch.state)")!
        }
        // Returning to the app from the system browser needs associated domains,
        // which need a paid Apple membership. See docs/product/native-apps-plan.md.
        defer { embedded = nil }
        return try await withCheckedThrowingContinuation { continuation in
            embedded = EmbeddedSignIn(url: url, continuation: continuation)
        }
        #else
        do {
            return try await browser.authenticate(
                using: url, callback: .https(host: TwitchSignIn.callbackHost, path: TwitchSignIn.callbackPath),
                additionalHeaderFields: [:]
            )
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            throw SignInError.cancelled
        }
        #endif
    }

    private func verify(_ challenge: MFAChallenge) {
        let code = code.filter { !$0.isWhitespace && $0 != "-" }.uppercased()
        attempt { try await finish(session.api.verify(code: code, for: challenge)) }
    }

    private func finish(_ tokens: TokenResponse) async throws {
        try await session.signIn(with: tokens)
        // As on the website: only after a plain sign-in, not one on the way to something.
        if purpose == nil { await session.offerInterests() }
    }

    private func attempt(_ step: @escaping @MainActor () async throws -> Void) {
        guard !isWorking else { return }
        problem = nil
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                try await step()
            } catch SignInError.cancelled {
            } catch SignInError.denied {
                problem = "Twitch didn't share your account, so you're not signed in."
            } catch APIError.offline {
                problem = "You're offline. Check your connection and try again."
            } catch APIError.server(_, _, let code) where code == "MFA_CHALLENGE_EXPIRED" || code == "MFA_CHALLENGE_EXHAUSTED" {
                challenge = nil
                self.code = ""
                problem = "That took too long or used too many codes. Start again with Twitch."
            } catch APIError.server(status: 401, _, _) where challenge != nil {
                problem = "That code isn't right. Check it and try again."
            } catch APIError.server(status: 403, let message?, _) {
                problem = message
            } catch {
                problem = "Signing in didn't work. Try again in a moment."
            }
        }
    }
}
