package tv.clpr.app

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import java.io.InputStream
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import okhttp3.MediaType.Companion.toMediaTypeOrNull
import okhttp3.RequestBody
import okio.BufferedSink

/** The draft, kept on the device. */
class DraftStore(context: Context) {
    private val preferences = context.getSharedPreferences("submission", Context.MODE_PRIVATE)

    fun load(): SubmissionDraft = preferences.getString("draft", null)
        ?.let { runCatching { json.decodeFromString<SubmissionDraft>(it) }.getOrNull() } ?: SubmissionDraft()

    fun save(draft: SubmissionDraft) = preferences.edit().run {
        if (draft == SubmissionDraft()) remove("draft") else putString("draft", json.encodeToString(draft))
        apply()
    }
}

/** A video chosen for upload. [open] reads it from the start each time. */
class PickedVideo(val name: String, val size: Long, val type: String, val open: () -> InputStream)

/** Sends a video in pieces, so it is never held in memory, and reports how far it got from 0 to 1. */
private class VideoBody(private val video: PickedVideo, private val onProgress: (Float) -> Unit) : RequestBody() {
    override fun contentType() = video.type.toMediaTypeOrNull()

    override fun contentLength() = video.size

    override fun writeTo(sink: BufferedSink) {
        video.open().use { input ->
            val piece = ByteArray(64 * 1024)
            var sent = 0L
            while (true) {
                val count = input.read(piece)
                if (count < 0) break
                sink.write(piece, 0, count)
                sent += count
                if (video.size > 0) onProgress(sent.toFloat() / video.size)
            }
        }
    }
}

enum class Source(val label: String) { Link("Link"), Video("Video file") }

/** What is known about the clip at the address. */
sealed interface Check {
    data object None : Check
    data object Unsupported : Check
    data object Checking : Check
    data class Found(val preview: ClipPreview) : Check
    data class AlreadyOnClpr(val clipId: String?) : Check
    data class NoPreview(val message: String) : Check
}

/** The submit screen. It starts from the saved draft, or with the clip [shared] by another app. */
class SubmitModel(
    private val api: ApiClient,
    saved: SubmissionDraft,
    private val save: (SubmissionDraft) -> Unit,
    shared: String? = null,
) : ViewModel() {
    var draft by mutableStateOf(saved)
        private set
    var source by mutableStateOf(Source.Link)
        private set
    var check by mutableStateOf<Check>(Check.None)
        private set
    var video by mutableStateOf<PickedVideo?>(null)
        private set
    var problem by mutableStateOf<String?>(null)
        private set

    /** The submission that was just made. */
    var sent by mutableStateOf<Submission?>(null)
        private set
    var isSending by mutableStateOf(false)
        private set

    /** How much of the video has been sent, from 0 to 1. */
    var progress by mutableFloatStateOf(0f)
        private set
    private var sending: Job? = null

    /** An address another app shared, while the draft still says something about another clip. */
    var offered by mutableStateOf<String?>(null)
        private set

    init {
        if (shared != null) take(shared)
    }

    /**
     * Starts over with the address in text from another app. It asks first if that would lose
     * something typed, and refuses while a clip is being sent.
     */
    fun take(shared: String): Boolean {
        if (isSending) return false
        val link = address(shared)
        source = Source.Link
        if (link == draft.link || !draft.saysMore) startOver(link) else offered = link
        return true
    }

    fun startOver(link: String) {
        offered = null
        sent = null
        if (link != draft.link) edit { SubmissionDraft(link) }
    }

    fun keepDraft() {
        offered = null
    }

    val address get() = ClipAddress.of(draft.link)
    val isUploading get() = isSending && source == Source.Video

    val canSubmit
        get() = !isSending && !draft.titleIsTooShort && when (source) {
            Source.Video -> video != null
            Source.Link -> check !is Check.AlreadyOnClpr && address?.link != null
        }

    fun edit(change: (SubmissionDraft) -> SubmissionDraft) {
        val changed = change(draft)
        if (changed == draft) return
        if (changed.link != draft.link) problem = null
        draft = changed
        save(changed)
    }

    fun choose(source: Source) {
        this.source = source
        problem = null
    }

    fun choose(video: PickedVideo?) {
        problem = null
        if (video == null) {
            problem = "Couldn't read that video. Choose it again."
        } else if (video.size > LARGEST_VIDEO) {
            problem = "That video is larger than 1 GB. Choose a smaller one."
        }
        this.video = video?.takeIf { problem == null }
    }

    /** Checks the address once it has stopped changing. */
    suspend fun lookUp() {
        check = Check.None
        edit { it.dropSuggestions(unlessFor = address?.link) }
        delay(500)
        when (val found = address) {
            null, is ClipAddress.External -> Unit
            ClipAddress.Unsupported -> check = Check.Unsupported
            is ClipAddress.Twitch -> lookUp(found)
        }
    }

    private suspend fun lookUp(clip: ClipAddress.Twitch) = coroutineScope {
        check = Check.Checking
        // If this check fails, submitting still refuses a clip that is already there.
        val status = async {
            try {
                api.clipStatus(clip.slug)
            } catch (_: ApiError) {
                null
            }
        }
        val preview = async {
            try {
                Check.Found(api.preview(clip.link))
            } catch (error: ApiError) {
                val said = (error as? ApiError.Server)?.takeIf { it.status == 400 }?.message
                Check.NoPreview(said ?: "Couldn't load a preview. You can still submit the clip.")
            }
        }
        val existing = status.await()
        if (existing != null && existing.exists && !existing.canBeClaimed) {
            preview.cancel()
            check = Check.AlreadyOnClpr(existing.clip?.id)
        } else {
            val answer = preview.await()
            if (answer is Check.Found) edit { it.fill(answer.preview, clip.link) }
            check = answer
        }
    }

    fun send() {
        if (!canSubmit) return
        problem = null
        isSending = true
        progress = 0f
        val draft = draft
        val video = video.takeIf { source == Source.Video }
        val address = address.takeIf { video == null }
        sending = viewModelScope.launch {
            try {
                sent = if (video != null) {
                    api.uploadVideo(draft, video.name, VideoBody(video) { progress = it })
                } else {
                    api.submit(draft, checkNotNull(address?.link))
                }
                edit { SubmissionDraft() }
                this@SubmitModel.video = null
                check = Check.None
            } catch (error: ApiError) {
                problem = error.submissionProblem(address)
            } finally {
                isSending = false
            }
        }
    }

    fun cancelUpload() {
        sending?.cancel()
    }

    fun submitAnother() {
        sent = null
    }

    companion object {
        /** The server's default limit for an uploaded video. */
        const val LARGEST_VIDEO = 1L shl 30

        /** The address in text another app shared, which may say more than the address. */
        fun address(text: String) =
            text.split(Regex("\\s+")).firstOrNull { "://" in it } ?: text.trim()
    }
}
