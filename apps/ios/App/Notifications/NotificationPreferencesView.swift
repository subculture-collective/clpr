import SwiftUI

/// Each change is saved at once.
struct NotificationPreferencesView: View {
    @Environment(Session.self) private var session

    var body: some View {
        let api = session.api
        Loaded("preferences", load: { try await api.notificationPreferences() }) { $preferences in
            PreferencesForm(preferences: $preferences)
        }
        .navigationTitle("Preferences")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
    }
}

private struct PreferencesForm: View {
    private struct Choice {
        let key: String
        let title: String
        let detail: String

        init(_ key: String, _ title: String, _ detail: String) {
            (self.key, self.title, self.detail) = (key, title, detail)
        }
    }

    private static let groups: [(title: String, choices: [Choice])] = [
        ("Account and security", [
            Choice("notify_login_new_device", "Login from new device", "When your account is used on a new device"),
            Choice("notify_failed_login", "Failed login attempts", "When someone fails to sign in to your account"),
            Choice("notify_password_changed", "Password changed", "When your password is changed"),
            Choice("notify_email_changed", "Email verified or changed", "When your email is verified or changed"),
        ]),
        ("Content", [
            Choice("notify_replies", "Reply to my comment", "When someone replies to your comment"),
            Choice("notify_mentions", "Mention in comment", "When someone mentions you in a comment"),
            Choice("notify_content_trending", "Content trending", "When your content starts trending"),
            Choice("notify_content_flagged", "Content flagged", "When your content is flagged for review"),
            Choice("notify_votes", "Vote milestones", "When your comments reach 10, 25, 50 votes and more"),
            Choice("notify_favorited_clip_comment", "Favorited clip comments", "Comments on a clip you favorited"),
        ]),
        ("Community", [
            Choice("notify_moderator_message", "Community moderator message", "Messages from community moderators"),
            Choice("notify_user_followed", "User followed me", "When another user follows you"),
            Choice("notify_comment_on_content", "Comment on my content", "When someone comments on your content"),
            Choice("notify_discussion_reply", "Reply to a discussion I'm in", "Replies where you're taking part"),
            Choice("notify_badges", "Badges and achievements", "When you earn a badge or achievement"),
            Choice("notify_rank_up", "Rank up", "When you reach a new rank"),
            Choice("notify_moderation", "Moderation actions", "Removed content, warnings and account actions"),
        ]),
        ("Creator notifications", [
            Choice("notify_clip_approved", "Clip approvals", "When your submitted clip is approved"),
            Choice("notify_clip_rejected", "Clip rejections", "When your submitted clip is rejected"),
            Choice("notify_clip_comments", "Comments on your clips", "When someone comments on a clip you made"),
            Choice("notify_clip_threshold", "Clip threshold alerts", "When your clips reach view or vote milestones"),
            Choice(
                "notify_streamer_digest", "Weekly streamer digest",
                "If you feature your clips: a Monday email with your top clips. Needs email notifications on."
            ),
        ]),
        ("Creator live notifications", [
            Choice("notify_broadcaster_live", "Creator live on clpr", "When creators you follow go live"),
        ]),
        ("Global and marketing", [
            Choice("notify_marketing", "Marketing and product emails", "New features, tips and promotions"),
            Choice("notify_policy_updates", "Policy updates", "Changes to the terms and privacy policy"),
            Choice("notify_platform_announcements", "Platform announcements", "News about clpr"),
        ]),
    ]

    @Binding var preferences: NotificationPreferences
    @Environment(Session.self) private var session
    @State private var asksToReset = false
    @State private var isResetting = false

    var body: some View {
        Form {
            Group {
                Section("Master settings") {
                    toggle(Choice("email_enabled", "Email notifications", "Turns all email notifications on or off"))
                    if preferences["email_enabled"] == .isOn(true) {
                        Picker("Email frequency", selection: frequency) {
                            Text("Immediate").tag("immediate")
                            Text("Daily digest").tag("daily")
                            Text("Weekly digest").tag("weekly")
                            Text("Never").tag("never")
                        }
                    }
                    toggle(Choice("in_app_enabled", "In-app notifications", "Show notifications in clpr"))
                }
                ForEach(Self.groups, id: \.title) { group in
                    Section(group.title) {
                        // The website doesn't let moderation notices be turned off.
                        ForEach(group.choices, id: \.key) { toggle($0).disabled($0.key == "notify_moderation") }
                    }
                }
                Section {
                    Button("Reset to defaults", role: .destructive) { asksToReset = true }
                        .disabled(isResetting)
                }
            }
            .listRowBackground(Theme.surface)
        }
        .themedForm()
        .alert("Reset all notification preferences?", isPresented: $asksToReset) {
            Button("Reset", role: .destructive, action: reset)
            Button("Cancel", role: .cancel) {}
        }
    }

    private func toggle(_ choice: Choice) -> some View {
        Toggle(isOn: Binding {
            preferences[choice.key] == .isOn(true)
        } set: {
            save(choice.key, .isOn($0))
        }) {
            VStack(alignment: .leading, spacing: 4) {
                Text(choice.title).foregroundStyle(Theme.textPrimary)
                Text(choice.detail).foregroundStyle(Theme.textSecondary)
            }
        }
        .tint(Theme.action)
    }

    private var frequency: Binding<String> {
        Binding {
            if case .text(let value) = preferences["email_digest"] { value } else { "daily" }
        } set: {
            save("email_digest", .text($0))
        }
    }

    private func save(_ key: String, _ value: PreferenceValue) {
        let api = session.api
        let before = preferences[key]
        preferences[key] = value
        let changed = preferences
        session.perform("change your notifications", failure: "Couldn't save your preferences.") {
            do {
                try await api.update(changed)
            } catch {
                preferences[key] = before
                throw error
            }
        }
    }

    private func reset() {
        let api = session.api
        session.perform("change your notifications", failure: "Couldn't reset your preferences.") {
            isResetting = true
            defer { isResetting = false }
            preferences = try await api.resetNotificationPreferences()
            session.show("Preferences reset.")
        }
    }
}
