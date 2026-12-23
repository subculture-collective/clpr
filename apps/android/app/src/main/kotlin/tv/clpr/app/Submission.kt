package tv.clpr.app

import java.text.DateFormat
import java.util.Date
import kotlin.time.Instant
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.add
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MultipartBody
import okhttp3.RequestBody

/** A clip someone sent to clpr, and what became of it. */
@Serializable
data class Submission(
    val id: String,
    /** Set once the clip is published. */
    val clipId: String? = null,
    val title: String? = null,
    val customTitle: String? = null,
    /** "pending", "approved" or "rejected". */
    val status: String,
    val rejectionReason: String? = null,
    val broadcasterName: String? = null,
    val gameName: String? = null,
    val thumbnailUrl: String? = null,
    val tags: List<String>? = null,
    val createdAt: Instant,
    val reviewedAt: Instant? = null,
) {
    val name get() = customTitle ?: title ?: "Untitled clip"

    val statusText
        get() = when (status) {
            "approved" -> "Approved"
            "rejected" -> "Not approved"
            else -> "Waiting for review"
        }
}

@Serializable
data class SubmissionStats(
    val totalSubmissions: Int,
    val approvedCount: Int,
    val rejectedCount: Int,
    val pendingCount: Int,
    /** A percentage. */
    val approvalRate: Double,
)

/** What Twitch says about a clip, before it is submitted. */
@Serializable
data class ClipPreview(
    val title: String,
    val streamerName: String,
    val gameName: String? = null,
    val viewCount: Int,
    /** Empty when Twitch has none. */
    val thumbnailUrl: String = "",
)

@Serializable
data class ClipStatus(val exists: Boolean, val canBeClaimed: Boolean, val clip: Found? = null) {
    @Serializable
    data class Found(val id: String)
}

/** A submission as it is being written. It stays on the device until it is sent. */
@Serializable
data class SubmissionDraft(
    val link: String = "",
    val title: String = "",
    val tags: List<String> = emptyList(),
    val isMature: Boolean = false,
    val reason: String = "",
    /** The title and tag filled in from Twitch for [suggestedFor], which another clip may replace. */
    val suggestedTitle: String? = null,
    val suggestedTag: String? = null,
    val suggestedFor: String? = null,
) {
    /** Titles are optional, but the server refuses very short ones. */
    val titleIsTooShort get() = title.trim().toByteArray().size in 1..2

    /** Whether someone typed more here than the link. */
    val saysMore get() = dropSuggestions(unlessFor = null).copy(link = "") != SubmissionDraft()

    fun fill(preview: ClipPreview, link: String): SubmissionDraft {
        var draft = dropSuggestions(unlessFor = link).copy(suggestedFor = link)
        if (draft.title.isEmpty()) draft = draft.copy(title = preview.title, suggestedTitle = preview.title)
        val tag = preview.gameName?.let(::tag)
        if (draft.tags.isEmpty() && tag != null) draft = draft.copy(tags = listOf(tag), suggestedTag = tag)
        return draft
    }

    /** Takes away what Twitch filled in for another clip, unless it has been edited since. */
    fun dropSuggestions(unlessFor: String?): SubmissionDraft {
        if (suggestedFor == null || suggestedFor == unlessFor) return this
        return copy(
            title = if (title == suggestedTitle) "" else title,
            tags = if (tags == listOfNotNull(suggestedTag)) emptyList() else tags,
            suggestedTitle = null, suggestedTag = null, suggestedFor = null,
        )
    }

    fun addTag(text: String): SubmissionDraft {
        val slug = tag(text) ?: return this
        return if (slug in tags || tags.size >= 10) this else copy(tags = tags + slug)
    }

    companion object {
        /** The server takes lowercase letters, numbers and hyphens, 2 to 50 of them. */
        fun tag(text: String): String? = text.lowercase().replace(Regex("[^a-z0-9\\s-]"), "")
            .split(Regex("[\\s-]+")).filter(String::isNotEmpty).joinToString("-").take(50).takeIf { it.length >= 2 }
    }
}

/** What the address field holds. */
sealed interface ClipAddress {
    /** The address to send. */
    val link: String?

    data class Twitch(val slug: String) : ClipAddress {
        override val link get() = "https://clips.twitch.tv/$slug"
    }

    /** Kick, TikTok or YouTube. The server works out which clip it is. */
    data class External(override val link: String) : ClipAddress

    data object Unsupported : ClipAddress {
        override val link: String? = null
    }

    companion object {
        const val ADVICE = "That isn't a clip link clpr can take. Use a Twitch, Kick, TikTok or YouTube clip link."

        /** Null while the field is empty. */
        fun of(text: String): ClipAddress? {
            val typed = text.trim()
            if (typed.isEmpty()) return null
            val full = if ("://" in typed) typed else "https://$typed"
            val url = full.toHttpUrlOrNull() ?: return Unsupported
            val path = url.pathSegments.filter(String::isNotEmpty)
            val slug = when (url.host) {
                "clips.twitch.tv" -> path.singleOrNull()?.takeIf { it != "embed" }
                "twitch.tv", "www.twitch.tv", "m.twitch.tv" ->
                    path.lastOrNull().takeIf { path.getOrNull(path.size - 2) == "clip" }
                else -> null
            }
            val isElsewhere = listOf("kick.com", "tiktok.com", "youtube.com", "youtu.be")
                .any { url.host == it || url.host.endsWith(".$it") }
            return when {
                slug != null && slug.matches(Regex("[A-Za-z0-9_-]+")) -> Twitch(slug)
                isElsewhere && path.isNotEmpty() -> External(full)
                else -> Unsupported
            }
        }
    }
}

/** Why a clip or video wasn't submitted, and what to do about it. */
fun ApiError.submissionProblem(address: ClipAddress?): String {
    val status = (this as? ApiError.Server)?.status
    val said = (this as? ApiError.Server)?.message
    val retryAfter = (this as? ApiError.RateLimited)?.retryAfter
    return when {
        this is ApiError.Offline -> "You're offline. Check your connection and try again."
        this is ApiError.SignedOut -> "Sign in and try again."
        // The submission limit answers with the time it lifts, other limits with seconds.
        retryAfter != null && retryAfter > 1_000_000_000 -> {
            val time = DateFormat.getTimeInstance(DateFormat.SHORT).format(Date(retryAfter * 1000L))
            "You've reached the limit of 10 submissions an hour and 20 a day. Try again after $time."
        }
        this is ApiError.RateLimited -> "Too many tries. Wait a while and try again."
        status == 413 -> "That video is too large. Choose a smaller one."
        status == 503 && said?.contains("not configured") == true ->
            "Video uploads aren't available right now. Submit a clip link instead."
        status == 503 -> "Submissions are temporarily unavailable. Try again shortly."
        status != null && status in 400..499 && said != null -> when {
            said == "unsupported source/platform" -> ClipAddress.ADVICE
            said.endsWith(".") -> said
            else -> "$said."
        }
        // The server fails this way when the clip was submitted before.
        status == 500 && address != null ->
            "Couldn't submit the clip. It may already be waiting for review. Check My submissions, or try again later."
        else -> "Couldn't submit. Try again in a moment."
    }
}

/** A row of My submissions: the totals come before the first page of clips. */
sealed interface SubmissionEntry {
    val id: String

    data class Totals(val stats: SubmissionStats) : SubmissionEntry {
        override val id get() = "stats"
    }

    data class Sent(val submission: Submission) : SubmissionEntry {
        override val id get() = submission.id
    }
}

@Serializable
class SubmissionPage(val data: List<Submission>? = null, val meta: Meta) {
    @Serializable
    class Meta(val page: Int, val totalPages: Int)
}

@Serializable
private class SubmittedAnswer(val submission: Submission)

suspend fun ApiClient.clipStatus(slug: String): ClipStatus = get("submissions/check/$slug")

suspend fun ApiClient.preview(link: String): ClipPreview =
    get<Envelope<ClipPreview>>("submissions/metadata", "url" to link).data

suspend fun ApiClient.submit(draft: SubmissionDraft, link: String): Submission {
    val body = buildJsonObject {
        put("clip_url", link)
        draft.title.trim().ifEmpty { null }?.let { put("custom_title", it) }
        putJsonArray("tags") { draft.tags.forEach(::add) }
        put("is_nsfw", draft.isMature)
        draft.reason.trim().ifEmpty { null }?.let { put("submission_reason", it) }
    }
    return send<SubmittedAnswer>(Method.POST, "submissions", body).submission
}

/** Sends a video file. It takes the draft's title, reason and mature mark. */
suspend fun ApiClient.uploadVideo(draft: SubmissionDraft, name: String, video: RequestBody): Submission {
    val form = MultipartBody.Builder().setType(MultipartBody.FORM).apply {
        addFormDataPart("is_nsfw", "${draft.isMature}")
        draft.title.trim().ifEmpty { null }?.let { addFormDataPart("custom_title", it) }
        draft.reason.trim().ifEmpty { null }?.let { addFormDataPart("submission_reason", it) }
        addFormDataPart("file", name, video)
    }.build()
    return decode<SubmittedAnswer>(upload("submissions/upload", form)).submission
}

/** The last few sent, newest first. */
suspend fun ApiClient.recentSubmissions(): List<Submission> =
    get<SubmissionPage>("submissions", "page" to "1", "limit" to "5").data.orEmpty()

suspend fun ApiClient.submissions(page: Int): Page<SubmissionEntry, Int> {
    val found = get<SubmissionPage>("submissions", "page" to "$page", "limit" to "20")
    val entries: List<SubmissionEntry> = found.data.orEmpty().map(SubmissionEntry::Sent)
    // The totals are extra; the list is complete without them.
    val totals = if (page != 1 || entries.isEmpty()) {
        null
    } else {
        try {
            SubmissionEntry.Totals(get<Envelope<SubmissionStats>>("submissions/stats").data)
        } catch (_: ApiError) {
            null
        }
    }
    return Page(listOfNotNull(totals) + entries, if (found.meta.page < found.meta.totalPages) page + 1 else null)
}
