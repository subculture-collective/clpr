import SwiftUI

/// Works without an account too.
struct ContactForm: View {
    enum Topic: String, CaseIterable, Encodable {
        case feedback, account, billing, abuse

        var title: String {
            switch self {
            case .feedback: "Feedback"
            case .account: "Account help"
            case .billing: "Billing"
            case .abuse: "Abuse"
            }
        }
    }

    struct Message: Encodable, Equatable, Sendable {
        var category = Topic.feedback
        var email = ""
        var subject = ""
        var message = ""

        /// The API's own limits.
        var isComplete: Bool { email.contains("@") && subject.trimmed.count >= 3 && message.trimmed.count >= 10 }

        var trimmed: Message {
            Message(category: category, email: email.trimmed, subject: subject.trimmed, message: message.trimmed)
        }
    }

    let api: APIClient
    @Environment(Session.self) private var session
    @State private var message = Message()

    var body: some View {
        NavigationStack {
            FormSheet(
                heading: "Write to us", action: "Send", failure: "Couldn't send the message.",
                isComplete: message.isComplete,
                save: {
                    try await api.send(.post, "contact", body: message.trimmed)
                    session.show("Message sent. We'll answer by email.")
                },
                explain: { if case .server(status: 400, _, _) = $0 { "Check your email address." } else { nil } }
            ) {
                Section {
                    Picker("What is it about?", selection: $message.category) {
                        ForEach(Topic.allCases, id: \.self) { Text($0.title) }
                    }
                    FormField("Your email address", text: $message.email, limit: 255)
                        .keyboardType(.emailAddress)
                        .textContentType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    FormField("Subject", text: $message.subject, limit: 200)
                    FormField("Message (at least 10 characters)", text: $message.message, limit: 5000, isLong: true)
                } footer: {
                    FormNote("We use your email address only to answer you. To ask for a copy of your data or to delete your account, write to privacy@clpr.tv.")
                }
            }
        }
        .onAppear { if message.email.isEmpty { message.email = session.account?.email ?? "" } }
    }
}
