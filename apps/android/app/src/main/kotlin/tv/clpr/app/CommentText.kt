package tv.clpr.app

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.withLink
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import org.commonmark.ext.autolink.AutolinkExtension
import org.commonmark.node.BlockQuote
import org.commonmark.node.BulletList
import org.commonmark.node.Code
import org.commonmark.node.Emphasis
import org.commonmark.node.FencedCodeBlock
import org.commonmark.node.HardLineBreak
import org.commonmark.node.Heading
import org.commonmark.node.HtmlBlock
import org.commonmark.node.HtmlInline
import org.commonmark.node.IndentedCodeBlock
import org.commonmark.node.Link
import org.commonmark.node.ListItem
import org.commonmark.node.Node
import org.commonmark.node.OrderedList
import org.commonmark.node.Paragraph
import org.commonmark.node.SoftLineBreak
import org.commonmark.node.StrongEmphasis
import org.commonmark.node.Text as Words
import org.commonmark.parser.Parser

data class MarkdownBlock(
    val text: AnnotatedString,
    val marker: String? = null,
    val isQuote: Boolean = false,
    val isCode: Boolean = false,
    val isHeading: Boolean = false,
)

private val parser = Parser.builder().extensions(listOf(AutolinkExtension.create())).build()

fun markdownBlocks(source: String): List<MarkdownBlock> = buildList { addBlocks(parser.parse(source), isQuote = false) }

private val Node.children get() = generateSequence(firstChild) { it.next }

private fun MutableList<MarkdownBlock>.addBlocks(parent: Node, isQuote: Boolean) {
    for (node in parent.children) {
        when (node) {
            is Paragraph -> add(MarkdownBlock(inline(node), isQuote = isQuote))
            is Heading -> add(MarkdownBlock(inline(node), isQuote = isQuote, isHeading = true))
            is BlockQuote -> addBlocks(node, isQuote = true)
            is BulletList -> node.children.filterIsInstance<ListItem>().forEach { addItem(it, "•", isQuote) }
            is OrderedList -> node.children.filterIsInstance<ListItem>().forEachIndexed { index, item ->
                addItem(item, "${(node.markerStartNumber ?: 1) + index}.", isQuote)
            }
            is FencedCodeBlock -> add(code(node.literal, isQuote))
            is IndentedCodeBlock -> add(code(node.literal, isQuote))
            // Raw HTML shows as written.
            is HtmlBlock -> add(MarkdownBlock(AnnotatedString(node.literal), isQuote = isQuote))
        }
    }
}

private fun MutableList<MarkdownBlock>.addItem(item: ListItem, marker: String, isQuote: Boolean) {
    val start = size
    addBlocks(item, isQuote)
    if (size > start) set(start, get(start).copy(marker = marker))
}

private fun code(literal: String, isQuote: Boolean) =
    MarkdownBlock(AnnotatedString(literal.removeSuffix("\n")), isQuote = isQuote, isCode = true)

private fun inline(node: Node) = buildAnnotatedString { addInline(node) }

private fun AnnotatedString.Builder.addInline(parent: Node) {
    for (node in parent.children) {
        when (node) {
            is Words -> append(node.literal)
            is Code -> withStyle(SpanStyle(fontFamily = FontFamily.Monospace)) { append(node.literal) }
            is HtmlInline -> append(node.literal)
            is SoftLineBreak -> append(" ")
            is HardLineBreak -> append("\n")
            is Emphasis -> withStyle(SpanStyle(fontStyle = FontStyle.Italic)) { addInline(node) }
            is StrongEmphasis -> withStyle(SpanStyle(fontWeight = FontWeight.Bold)) { addInline(node) }
            // Only web and mail addresses open; anything else stays as text.
            is Link -> if (SAFE_LINK.containsMatchIn(node.destination)) {
                val style = SpanStyle(color = Theme.link, textDecoration = TextDecoration.Underline)
                withLink(LinkAnnotation.Url(node.destination, TextLinkStyles(style))) { addInline(node) }
            } else {
                addInline(node)
            }
            else -> addInline(node)
        }
    }
}

private val SAFE_LINK = Regex("^(https?|mailto):", RegexOption.IGNORE_CASE)

/** A comment's Markdown as formatted text. */
@Composable
fun CommentText(source: String) {
    val blocks = remember(source) { markdownBlocks(source) }
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        blocks.forEach { block ->
            Row(Modifier.height(IntrinsicSize.Min), Arrangement.spacedBy(8.dp)) {
                if (block.isQuote) Box(Modifier.width(3.dp).fillMaxHeight().background(Theme.border))
                block.marker?.let { Text(it, color = Theme.textTertiary, style = Theme.body) }
                val style = when {
                    block.isCode -> Theme.data
                    block.isHeading -> Theme.title
                    else -> Theme.body
                }
                Text(
                    block.text,
                    if (block.isCode) Modifier.fillMaxWidth().background(Theme.surface).padding(8.dp) else Modifier,
                    if (block.isQuote) Theme.textSecondary else Theme.textPrimary,
                    style = style,
                )
            }
        }
    }
}
