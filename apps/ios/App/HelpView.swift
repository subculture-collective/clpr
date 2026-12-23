import SwiftUI

/// Pages of clpr.tv that the app opens in the browser.
enum Website {
    static let home = URL(string: "https://clpr.tv/")!
    static let contact = home.appending(path: "contact")
    static let settings = home.appending(path: "settings")
    static let privacyEmail = "privacy@clpr.tv"
    static let privacy = home.appending(path: "privacy")
    static let terms = home.appending(path: "terms")

    /// The contact form, filled in to report a clip. It needs no account.
    static func report(clip: UUID) -> URL {
        contact.appending(queryItems: [URLQueryItem(name: "clip", value: clip.uuidString.lowercased())])
    }
}

struct HelpView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                heading("Contact us")
                text("Send a question or a problem from our website. To report a clip, open it and tap Report this clip.")
                link("Open the contact form", to: Website.contact)
                // Keep this in step with the website's privacy page and PrivacyInfo.xcprivacy.
                heading("What this app sends")
                text("There are no analytics or ads in this app, and you can watch without an account.")
                text("clpr.tv receives your IP address and device type with each request. It stores the words you search for, linked to your account while you're signed in.")
                text("If you sign in, clpr.tv receives your Twitch name, picture and email address, and stores what you do with your account, like votes, comments, saved clips and your settings. The app keeps your sign-in on this device, outside backups.")
                text("If you submit a clip, clpr.tv receives the link or the video you pick and what you write about it. The app reads only that video from your photos, and keeps an unfinished link submission on this device.")
                text("Clip pictures come from Twitch. Pressing Play loads Twitch's own player, which may set cookies and collect data under Twitch's privacy policy.")
                link("Read the privacy policy", to: Website.privacy)
                if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
                   let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String {
                    Text("Version \(version) (\(build))")
                        .font(Theme.data)
                        .foregroundStyle(Theme.textTertiary)
                        .padding(.top, 12)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.background)
        .navigationTitle("Help and privacy")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .font(Theme.title)
            .foregroundStyle(Theme.textPrimary)
            .padding(.top, 12)
            .accessibilityAddTraits(.isHeader)
    }

    private func text(_ text: String) -> some View {
        Text(text).font(Theme.body).foregroundStyle(Theme.textSecondary)
    }

    private func link(_ title: String, to url: URL) -> some View {
        Link(destination: url) {
            Text(title)
                .font(Theme.title)
                .foregroundStyle(Theme.link)
                .frame(maxWidth: .infinity, minHeight: 48)
                .border(Theme.link)
        }
    }
}
