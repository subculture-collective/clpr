import SwiftUI

extension View {
    /// Keeps CLPR's background behind a form or list.
    func themedForm() -> some View {
        scrollContentBackground(.hidden).background(Theme.background).font(Theme.body)
    }
}

/// The one main thing to do on a screen.
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.title)
            .foregroundStyle(isEnabled ? Theme.background : Theme.textSecondary)
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(isEnabled ? Theme.action : Theme.surface)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .contentShape(.rect)
    }
}

/// Another thing to do, with an outline.
struct SecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let color = isEnabled ? Theme.link : Theme.textTertiary
        configuration.label
            .font(Theme.title)
            .foregroundStyle(color)
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity, minHeight: 48)
            .border(color)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .contentShape(.rect)
    }
}

extension ButtonStyle where Self == PrimaryButtonStyle {
    static var primary: Self { .init() }
}

extension ButtonStyle where Self == SecondaryButtonStyle {
    static var secondary: Self { .init() }
}

struct Avatar: View {
    let url: URL?
    let name: String
    var size: CGFloat = 40

    var body: some View {
        Theme.surface
            .overlay {
                Text(name.prefix(1).uppercased()).font(Theme.title).foregroundStyle(Theme.textSecondary)
            }
            .overlay {
                AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { Color.clear }
            }
            .frame(width: size, height: size)
            .clipShape(.circle)
            .accessibilityHidden(true)
    }
}

/// Loads one thing and shows it, or says why it couldn't. `content` can change the
/// loaded value, for screens that edit it.
struct Loaded<Value: Sendable, Content: View>: View {
    /// What is loading, in lowercase and plural: "settings".
    private let items: String
    private let load: @Sendable () async throws -> Value
    private let content: (Binding<Value>) -> Content
    @State private var value: Value?
    @State private var error: APIError?
    @State private var attempt = 0

    init(
        _ items: String, load: @escaping @Sendable () async throws -> Value,
        @ViewBuilder content: @escaping (Binding<Value>) -> Content
    ) {
        self.items = items
        self.load = load
        self.content = content
    }

    var body: some View {
        Group {
            if let value {
                content(Binding { self.value ?? value } set: { self.value = $0 })
                    .refreshable { await reload() }
            } else if let error {
                ContentUnavailableView {
                    Text(error.title(for: items)).font(Theme.title)
                } description: {
                    Text(error.advice).font(Theme.body)
                } actions: {
                    if !error.isMissing { RetryButton { attempt += 1 } }
                }
            } else {
                ProgressView("Loading \(items)").font(Theme.body).foregroundStyle(Theme.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
        .task(id: attempt) {
            if value == nil { await reload() }
        }
    }

    private func reload() async {
        error = nil
        do {
            value = try await load()
        } catch is CancellationError {
        } catch {
            self.error = error as? APIError ?? .invalidResponse
        }
    }
}

/// Shows the session's short messages above the tab bar.
struct NoticeView: View {
    @Environment(Session.self) private var session

    var body: some View {
        if let notice = session.notice {
            Text(notice.text)
                .font(Theme.body)
                .foregroundStyle(notice.isProblem ? Theme.warning : Theme.textPrimary)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(Theme.surface)
                .border(notice.isProblem ? Theme.warning : Theme.border)
                .padding(.horizontal, 16)
                .padding(.bottom, 64)
                .onTapGesture { session.notice = nil }
                .transition(.opacity)
                .task(id: notice.id) {
                    AccessibilityNotification.Announcement(notice.text).post()
                    try? await Task.sleep(for: .seconds(4))
                    if session.notice?.id == notice.id { session.notice = nil }
                }
        }
    }
}
