package tv.clpr.app

import android.content.SharedPreferences
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import androidx.core.content.edit

/** The Markdown the composer's buttons add. */
enum class MarkdownFormat {
    Bold, Italic, Link, Quote;

    /** The new text and what to select in it. */
    fun apply(value: TextFieldValue): TextFieldValue {
        val text = value.text
        val start = value.selection.min
        val end = value.selection.max
        val chosen = text.substring(start, end)
        return when (this) {
            Bold, Italic -> {
                val mark = if (this == Bold) "**" else "*"
                TextFieldValue(
                    text.replaceRange(start, end, "$mark$chosen$mark"), TextRange(start + mark.length, end + mark.length),
                )
            }
            // The address is selected, ready to be pasted over.
            Link -> {
                val label = chosen.ifEmpty { "link" }
                val address = start + label.length + 3
                TextFieldValue(text.replaceRange(start, end, "[$label](https://)"), TextRange(address, address + 8))
            }
            Quote -> {
                val line = text.lastIndexOf('\n', start - 1) + 1
                TextFieldValue(text.substring(0, line) + "> " + text.substring(line), TextRange(start + 2, end + 2))
            }
        }
    }
}

/** Comments being written and not sent, kept on the device: one for each clip and one for each reply. */
interface CommentDrafts {
    operator fun get(key: String): String

    operator fun set(key: String, text: String)
}

class SavedDrafts(private val preferences: SharedPreferences) : CommentDrafts {
    override fun get(key: String) = preferences.getString(key, null).orEmpty()

    override fun set(key: String, text: String) {
        preferences.edit { if (text.isEmpty()) remove(key) else putString(key, text) }
    }
}

class MemoryDrafts : CommentDrafts {
    private val texts = mutableMapOf<String, String>()

    override fun get(key: String) = texts[key].orEmpty()

    override fun set(key: String, text: String) {
        texts[key] = text
    }
}
