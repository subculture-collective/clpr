import SwiftUI

/// Something to ask about before doing it.
struct Confirmation: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    let button: String
    var isHarmful = true
    /// "Couldn't ban them."
    let failure: String
    let action: @MainActor () async throws -> Void
}

extension Session {
    /// Runs a decision that another moderator may have made first, then lets the lists load again.
    func decide(_ failure: String, _ action: @escaping @MainActor () async throws -> Void) {
        perform("moderate", failure: failure) {
            do {
                try await action()
            } catch let APIError.server(status, message?, _) where status == 404 || status == 409 {
                self.show(message, isProblem: true)
            }
            self.moderationVersion += 1
        }
    }

    /// What to say when a form finds that another moderator got there first.
    func staleMessage(_ error: APIError) -> String? {
        guard case let .server(status, message, _) = error, status == 404 || status == 409 else { return nil }
        moderationVersion += 1
        return message
    }
}

private struct Confirming: ViewModifier {
    @Binding var confirmation: Confirmation?
    @Environment(Session.self) private var session

    func body(content: Content) -> some View {
        content.alert(
            confirmation?.title ?? "", isPresented: Binding { confirmation != nil } set: { if !$0 { confirmation = nil } },
            presenting: confirmation
        ) { asked in
            Button(asked.button, role: asked.isHarmful ? .destructive : nil) {
                session.decide(asked.failure, asked.action)
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text($0.message) }
    }
}

extension View {
    func confirms(_ confirmation: Binding<Confirmation?>) -> some View {
        modifier(Confirming(confirmation: confirmation))
    }
}

extension APIError {
    /// What the API said was wrong with what was typed.
    var complaint: String? {
        if case let .server(status, message?, _) = self, [400, 409].contains(status) { message } else { nil }
    }
}

/// A button that shows what a list is filtered by and opens the other choices.
struct FilterMenu<Choice: Hashable & CaseIterable>: View where Choice.AllCases: RandomAccessCollection {
    let title: String
    @Binding var choice: Choice
    let name: (Choice) -> String

    var body: some View {
        Menu {
            Picker(title, selection: $choice) {
                ForEach(Choice.allCases, id: \.self) { Text(name($0)) }
            }
        } label: {
            Text("\(title): \(name(choice))")
                .font(Theme.body)
                .foregroundStyle(Theme.link)
                .frame(minHeight: 44)
                .contentShape(.rect)
        }
    }
}

/// Buttons side by side, or above one another when text is large.
struct ButtonRow<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 8))
            : AnyLayout(HStackLayout(spacing: 8))
        layout { content }
    }
}

/// A name and what belongs to it.
struct FactRow: View {
    let name: String
    let value: String

    init(_ name: String, _ value: String) {
        self.name = name
        self.value = value
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(Theme.data).foregroundStyle(Theme.textTertiary)
            Text(value).font(Theme.body).foregroundStyle(Theme.textPrimary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// The paging that the admin lists use.
struct PageCount: Decodable, Sendable {
    let page: Int
    let total: Int
    let totalPages: Int
}

struct AdminList<Item: Decodable & Sendable>: Decodable, Sendable {
    /// The API sends null for an empty list.
    let data: [Item]?
    let meta: PageCount

    var page: Page<Item, Int> { Page(items: data ?? [], next: meta.page < meta.totalPages ? meta.page + 1 : nil) }
}

extension Date {
    var moderationText: String { formatted(date: .abbreviated, time: .shortened) }
}
