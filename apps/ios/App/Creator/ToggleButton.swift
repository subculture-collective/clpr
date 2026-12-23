import SwiftUI

/// Turns following or bookmarking on and off. It shows the new state at once,
/// and goes back if the request fails.
struct ToggleButton: View {
    @Binding var isOn: Bool
    /// What the button says while off, and while on.
    let titles: (off: String, on: String)
    /// Completes "Sign in to …" and "Couldn't …": "follow xQc" and "unfollow xQc".
    let actions: (off: String, on: String)
    let change: @Sendable (Bool) async throws -> Void
    @Environment(Session.self) private var session

    static func follow(
        _ name: String, isOn: Binding<Bool>, change: @escaping @Sendable (Bool) async throws -> Void
    ) -> ToggleButton {
        ToggleButton(
            isOn: isOn, titles: ("Follow", "Unfollow"), actions: ("follow \(name)", "unfollow \(name)"), change: change
        )
    }

    var body: some View {
        if isOn {
            button(titles.on).buttonStyle(.secondary)
        } else {
            button(titles.off).buttonStyle(.primary)
        }
    }

    private func button(_ title: String) -> some View {
        Button(title) {
            let target = !isOn
            let action = target ? actions.off : actions.on
            session.perform(action, failure: "Couldn't \(action).") {
                isOn = target
                do {
                    try await change(target)
                } catch {
                    isOn = !target
                    throw error
                }
            }
        }
    }
}
