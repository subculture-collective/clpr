import SwiftUI
import UIKit

/// CLPR's "Tally · Ultraviolet" tokens from docs/design-system.md.
enum Theme {
    static let background = Color(hex: 0x0E0C13)
    static let surface = Color(hex: 0x17141F)
    static let border = Color(hex: 0x27222F)
    static let textPrimary = Color(hex: 0xEEEDF7)
    static let textSecondary = Color(hex: 0xACA7BB)
    static let textTertiary = Color(hex: 0x8F8A9C)
    static let link = Color(hex: 0xB79BFF)
    static let action = Color(hex: 0xA07CFF)
    static let warning = Color(hex: 0xFFC24A)

    static let rank = Font.custom("BarlowCondensed-ExtraBold", size: 34, relativeTo: .title)
    static let title = Font.custom("BarlowCondensed-Bold", size: 20, relativeTo: .headline)
    static let body = Font.custom("Barlow-Regular", size: 15, relativeTo: .subheadline)
    static let data = Font.custom("IBMPlexMono-Medium", size: 12, relativeTo: .caption)

    /// What an empty field shows. The system's own colour is too faint to read on these backgrounds.
    static func placeholder(_ text: String) -> Text { Text(text).foregroundStyle(textTertiary) }

    @MainActor static func applyNavigationBar() {
        func font(_ size: CGFloat, _ style: UIFont.TextStyle) -> UIFont {
            let base = UIFont(name: "BarlowCondensed-Bold", size: size) ?? .boldSystemFont(ofSize: size)
            return UIFontMetrics(forTextStyle: style).scaledFont(for: base)
        }
        let bar = UINavigationBar.appearance()
        bar.largeTitleTextAttributes = [.font: font(36, .largeTitle), .foregroundColor: UIColor(textPrimary)]
        bar.titleTextAttributes = [.font: font(19, .headline), .foregroundColor: UIColor(textPrimary)]
    }
}

private extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double(hex >> 16 & 0xFF) / 255,
            green: Double(hex >> 8 & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}
