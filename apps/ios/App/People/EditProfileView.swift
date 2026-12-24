import SwiftUI

struct EditProfileView: View {
    let profile: Profile
    let onSave: () -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var displayName: String
    @State private var bio: String
    @State private var links: SocialLinks
    @State private var isSaving = false
    @State private var problem: String?

    /// The server's limits.
    private static let nameLimit = 100
    private static let bioLimit = 500
    private static let linkLimit = 255

    init(profile: Profile, onSave: @escaping () -> Void) {
        self.profile = profile
        self.onSave = onSave
        _displayName = State(initialValue: profile.displayName)
        _bio = State(initialValue: profile.bio ?? "")
        _links = State(initialValue: profile.links)
    }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section {
                        // Two lines tall, so the field is big enough to tap.
                        TextField(
                            "Display name", text: $displayName, prompt: Theme.placeholder("Display name"), axis: .vertical
                        ).lineLimit(2...3)
                    } header: {
                        Text("Display name")
                    } footer: {
                        Text("This is how your name appears. Your picture comes from Twitch.")
                    }
                    Section {
                        TextField(
                            "Tell us about yourself", text: $bio, prompt: Theme.placeholder("Tell us about yourself"),
                            axis: .vertical
                        ).lineLimit(4...10)
                    } header: {
                        Text("Bio")
                    } footer: {
                        Text("\(bio.count)/\(Self.bioLimit) characters")
                    }
                    Section("Social links") {
                        field("Website", \.website, prompt: "https://example.com")
                        field("Twitch", \.twitch, prompt: "Username")
                        field("YouTube", \.youtube, prompt: "Handle or address")
                        field("X", \.twitter, prompt: "Username")
                        field("Discord", \.discord, prompt: "Username")
                    }
                }
                .listRowBackground(Theme.surface)
                Section {
                    if let problem { Text(problem).foregroundStyle(Theme.warning) }
                    Button { Task { await save() } } label: {
                        if isSaving { ProgressView().accessibilityLabel("Working") } else { Text("Save profile") }
                    }
                    .buttonStyle(.primary)
                    .disabled(isSaving || displayName.trimmed.isEmpty)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }
            }
            .themedForm()
            .navigationTitle("Edit profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .onChange(of: displayName) { displayName = oneLine(displayName, Self.nameLimit) }
            .onChange(of: bio) { bio = String(bio.prefix(Self.bioLimit)) }
        }
    }

    private func field(
        _ name: String, _ key: WritableKeyPath<SocialLinks, String?>, prompt: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name).font(Theme.data).foregroundStyle(Theme.textSecondary).accessibilityHidden(true)
            TextField(prompt, text: Binding {
                links[keyPath: key] ?? ""
            } set: {
                let value = oneLine($0, Self.linkLimit)
                links[keyPath: key] = value.isEmpty ? nil : value
            }, prompt: Theme.placeholder(prompt), axis: .vertical)
            .lineLimit(2...3)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .accessibilityLabel(name)
        }
    }

    /// The fields are tall to be easy to tap, but what goes in them is one line.
    private func oneLine(_ text: String, _ limit: Int) -> String {
        String(text.replacing("\n", with: "").prefix(limit))
    }

    private func save() async {
        if let website = links.website, !website.hasPrefix("https://"), !website.hasPrefix("http://") {
            problem = "Enter a whole web address, like https://example.com."
            return
        }
        isSaving = true
        problem = nil
        defer { isSaving = false }
        do {
            try await session.api.updateProfile(displayName: displayName.trimmed, bio: bio.trimmed)
            if links != profile.links { try await session.api.updateSocialLinks(links) }
            await session.refreshAccount()
            onSave()
            dismiss()
            session.show("Profile saved.")
        } catch is CancellationError {
        } catch {
            problem = "Couldn't save your profile. \((error as? APIError ?? .invalidResponse).advice)"
        }
    }
}
