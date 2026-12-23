import Foundation

/// The Markdown the composer's buttons add.
enum MarkdownFormat: String, CaseIterable, Identifiable {
    case bold = "Bold"
    case italic = "Italic"
    case link = "Link"
    case quote = "Quote"

    var id: Self { self }

    /// The new text and what to select in it. Offsets are UTF-16.
    func apply(to text: String, selection: Range<Int>) -> (text: String, selection: Range<Int>) {
        let source = text as NSString
        let start = min(selection.lowerBound, source.length)
        let end = min(selection.upperBound, source.length)
        let range = NSRange(location: start, length: end - start)
        let chosen = source.substring(with: range)
        switch self {
        case .bold, .italic:
            let mark = self == .bold ? "**" : "*"
            let marked = source.replacingCharacters(in: range, with: mark + chosen + mark)
            return (marked, start + mark.count ..< end + mark.count)
        case .link:
            // The address is selected, ready to be pasted over.
            let label = chosen.isEmpty ? "link" : chosen
            let linked = source.replacingCharacters(in: range, with: "[\(label)](https://)")
            let address = start + label.utf16.count + 3
            return (linked, address ..< address + 8)
        case .quote:
            let line = source.lineRange(for: NSRange(location: start, length: 0)).location
            let quoted = source.replacingCharacters(in: NSRange(location: line, length: 0), with: "> ")
            return (quoted, start + 2 ..< end + 2)
        }
    }
}
