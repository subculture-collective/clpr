import SwiftUI

struct SettingsRoute: Hashable {}
struct TwoStepRoute: Hashable {}
struct StatisticsRoute: Hashable {}
struct InterestsRoute: Hashable {}
struct DeleteAccountRoute: Hashable {}

extension View {
    func settingsDestinations(api: APIClient) -> some View {
        navigationDestination(for: SettingsRoute.self) { _ in SettingsView(api: api) }
            .navigationDestination(for: TwoStepRoute.self) { _ in TwoStepView(api: api) }
            .navigationDestination(for: StatisticsRoute.self) { _ in StatisticsView(api: api) }
            .navigationDestination(for: InterestsRoute.self) { _ in InterestsView(api: api) }
            .navigationDestination(for: DeleteAccountRoute.self) { _ in DeleteAccountView() }
    }
}

/// The You tab's rows for someone's own numbers and settings.
struct SettingsLinks: View {
    @Environment(Session.self) private var session

    var body: some View {
        if session.isSignedIn {
            Divide()
            NavigationLink(value: StatisticsRoute()) {
                LinkRow(title: "Your statistics", detail: nil)
            }
            .buttonStyle(.plain)
            Divide()
            NavigationLink(value: SettingsRoute()) {
                LinkRow(title: "Settings", detail: nil)
            }
            .buttonStyle(.plain)
        }
    }
}

struct Divide: View {
    var body: some View { Rectangle().fill(Theme.border).frame(height: 1) }
}

struct SectionTitle: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(Theme.title)
            .foregroundStyle(Theme.textPrimary)
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

struct SettingsView: View {
    let api: APIClient
    @Environment(Session.self) private var session
    @State private var asksToSignOut = false

    var body: some View {
        Loaded("settings") { [api] in
            try await api.privacySettings()
        } content: { settings in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    privacy(settings)
                    Divide()
                    NavigationLink(value: InterestsRoute()) {
                        LinkRow(title: "Your interests", detail: "Topics and tags you want to see more of.")
                    }
                    .buttonStyle(.plain)
                    Divide()
                    NavigationLink(value: TwoStepRoute()) {
                        LinkRow(title: "Two-step sign-in", detail: "Ask for a code from your authenticator app.")
                    }
                    .buttonStyle(.plain)
                    Divide()
                    // The API finds someone's clips by their Twitch account.
                    if session.account?.creatorID != nil {
                        NavigationLink(value: CreatorRoute.countdowns) {
                            LinkRow(title: "Your clips in countdowns", detail: "Leave them out, or see where they placed.")
                        }
                        .buttonStyle(.plain)
                        Divide()
                    }
                    signOutEverywhere
                    Divide()
                    NavigationLink(value: DeleteAccountRoute()) {
                        LinkRow(title: "Delete account", detail: "And how to get a copy of your data.")
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private func privacy(_ saved: Binding<PrivacySettings>) -> some View {
        let settings = saved.wrappedValue
        SectionTitle("Privacy")
        paragraph("Who can see your profile")
        ForEach([("public", "Everyone"), ("followers", "Followers only"), ("private", "Only you")], id: \.0) { value, name in
            let isSelected = settings.profileVisibility == value
            Button {
                var changed = settings
                changed.profileVisibility = value
                change(saved, to: changed)
            } label: {
                HStack {
                    Text(name).foregroundStyle(Theme.textPrimary)
                    Spacer()
                    if isSelected {
                        Image(systemName: "checkmark").foregroundStyle(Theme.link).accessibilityHidden(true)
                    }
                }
                .font(Theme.body)
                .padding(.horizontal, 16)
                .frame(minHeight: 48)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
        }
        toggle("Show uppies on your profile", isOn: Binding { settings.showKarmaPublicly } set: { isOn in
            var changed = settings
            changed.showKarmaPublicly = isOn
            change(saved, to: changed)
        })
    }

    /// Shows the change at once, and takes it back if it can't be saved.
    private func change(_ saved: Binding<PrivacySettings>, to settings: PrivacySettings) {
        let before = saved.wrappedValue
        saved.wrappedValue = settings
        session.perform("change your settings", failure: "Couldn't save your settings.") { [api] in
            do {
                try await api.save(settings)
            } catch {
                // A later change has been sent with everything it shows.
                if saved.wrappedValue == settings { saved.wrappedValue = before }
                throw error
            }
        }
    }

    private var signOutEverywhere: some View {
        Button { asksToSignOut = true } label: {
            LinkRow(title: "Sign out everywhere", detail: "End every session, including this one.")
        }
        .buttonStyle(.plain)
        .confirmationDialog("Sign out everywhere?", isPresented: $asksToSignOut, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) {
                Task {
                    do {
                        try await session.signOutEverywhere()
                    } catch {
                        session.show(error, "Couldn't sign you out everywhere.")
                    }
                }
            }
        } message: {
            Text("You'll be signed out in every browser and app, including this one. It can take up to 15 minutes to reach every device.")
        }
    }

    private func toggle(_ title: String, isOn: Binding<Bool>) -> some View {
        Toggle(title, isOn: isOn)
            .font(Theme.body)
            .foregroundStyle(Theme.textPrimary)
            .tint(Theme.action)
            .padding(.horizontal, 16)
            .frame(minHeight: 56)
    }

    private func paragraph(_ text: String) -> some View {
        Text(text)
            .font(Theme.body)
            .foregroundStyle(Theme.textSecondary)
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
    }
}

/// Deleting an account and exporting data are switched off on the website, which gives this address.
struct DeleteAccountView: View {
    @Environment(Session.self) private var session
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("To delete your account or get a copy of your data, email \(Website.privacyEmail) from the address on your Twitch account.")
                    .font(Theme.body)
                    .foregroundStyle(Theme.textPrimary)
                    .textSelection(.enabled)
                Button("Email a deletion request") {
                    openURL(URL(string: "mailto:\(Website.privacyEmail)?subject=Delete%20my%20account")!) { accepted in
                        if !accepted {
                            session.show("There's no email app here. Write to \(Website.privacyEmail).", isProblem: true)
                        }
                    }
                }
                .buttonStyle(.primary)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.background)
        .navigationTitle("Delete account")
        .navigationBarTitleDisplayMode(.inline)
    }
}
