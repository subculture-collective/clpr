import SwiftUI

/// A comment's Markdown as formatted text. Foundation parses it; this lays out the blocks.
struct CommentText: View {
    let source: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(MarkdownBlock.parse(source)) { block in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if block.isQuote {
                        Rectangle().fill(Theme.border).frame(width: 3)
                    }
                    if let marker = block.marker {
                        Text(marker).foregroundStyle(Theme.textTertiary)
                    }
                    // A link in a line of text is too small to tap, so its line gets the room.
                    Text(block.text)
                        .font(block.isCode ? Theme.data : block.isHeading ? Theme.title : Theme.body)
                        .foregroundStyle(block.isQuote ? Theme.textSecondary : Theme.textPrimary)
                        .frame(maxWidth: .infinity, minHeight: block.hasLink ? 44 : 0, alignment: .leading)
                        .contentShape(.rect)
                        .padding(block.isCode ? 8 : 0)
                        .background(block.isCode ? Theme.surface : .clear)
                }
                .font(Theme.body)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct MarkdownBlock: Identifiable {
    let id: Int
    var text: AttributedString
    var marker: String?
    var isQuote = false
    var isCode = false
    var isHeading = false

    var hasLink: Bool { text.runs.contains { $0.link != nil } }

    static func parse(_ source: String) -> [MarkdownBlock] {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible
        )
        guard let parsed = try? AttributedString(markdown: source, options: options) else {
            return [MarkdownBlock(id: 0, text: AttributedString(source))]
        }
        var blocks: [MarkdownBlock] = []
        for run in parsed.runs {
            var piece = AttributedString(parsed[run.range])
            // Only web and mail addresses open; anything else stays as text.
            if let link = run.link, !["http", "https", "mailto"].contains(link.scheme?.lowercased()) {
                piece.link = nil
            } else if run.link != nil {
                piece.underlineStyle = .single
            }
            let parts = run.presentationIntent?.components ?? []
            let id = parts.first?.identity ?? 0
            if blocks.last?.id == id {
                blocks[blocks.count - 1].text += piece
                continue
            }
            var block = MarkdownBlock(id: id, text: piece)
            var ordinal: Int?
            for part in parts {
                switch part.kind {
                case .blockQuote: block.isQuote = true
                case .codeBlock: block.isCode = true
                case .header: block.isHeading = true
                case .listItem(let number): ordinal = number
                case .orderedList: if let ordinal, block.marker == nil { block.marker = "\(ordinal)." }
                case .unorderedList: if ordinal != nil, block.marker == nil { block.marker = "•" }
                default: break
                }
            }
            if block.isCode, block.text.characters.last == "\n" {
                block.text.characters.removeLast()
            }
            blocks.append(block)
        }
        return blocks
    }
}
