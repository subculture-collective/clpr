package tv.clpr.app

import android.content.Context
import java.io.IOException
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNamingStrategy
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.put
import okhttp3.Call
import okhttp3.Callback
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener

sealed class ApiError : Exception() {
    data object Offline : ApiError() { private fun readResolve(): Any = Offline }

    /** The request needs an account, or the session ended. */
    data object SignedOut : ApiError() { private fun readResolve(): Any = SignedOut }
    data object InvalidResponse : ApiError() { private fun readResolve(): Any = InvalidResponse }
    data class RateLimited(val retryAfter: Int?) : ApiError()

    /** [code] is the API's own name for the problem, like "MFA_CHALLENGE_EXPIRED". */
    data class Server(val status: Int, override val message: String?, val code: String? = null) : ApiError()
}

enum class Method { GET, POST, PUT, PATCH, DELETE }

/** One page of a list. [next] asks for the page after it; null on the last page. */
data class Page<out Item, out Cursor>(val items: List<Item>, val next: Cursor?)

/**
 * The CLPR API. OkHttp keeps no cookies and no copies of responses unless told to.
 * Requests for each feature are extension functions beside its screens.
 */
class ApiClient(
    private val http: OkHttpClient,
    val baseUrl: HttpUrl,
    val credentials: Credentials = Credentials(MemoryStore()),
) {
    suspend fun clips(page: Int): Page<Clip, Int> {
        val found = get<ClipResponse>("clips", "sort" to "hot", "page" to "$page", "limit" to "25")
        return Page(found.data, if (found.meta.hasNext) page + 1 else null)
    }

    suspend fun clip(id: String): Clip = get<ClipDetailResponse>("clips/$id").data

    suspend fun clips(collection: ClipCollection, page: Int): Page<Clip, Int> {
        val paging = arrayOf("page" to "$page", "limit" to "25")
        val filter = when (collection.kind) {
            ClipCollection.Kind.Topic -> return topicClips(collection.id, CategorySort.Hot, FeedChoice.Timeframe.All, page)
            ClipCollection.Kind.ClippedBy -> {
                val found = get<ClipResponse>("creators/${collection.id}/clips", *paging)
                return Page(found.data, if (found.meta.hasNext) page + 1 else null)
            }
            ClipCollection.Kind.Creator -> arrayOf("broadcaster_id" to collection.id, "sort" to "new")
            ClipCollection.Kind.Category -> arrayOf("twitch_category_id" to collection.id, "sort" to "hot")
        }
        val found = get<ClipResponse>("clips", *filter, *paging)
        return Page(found.data, if (found.meta.hasNext) page + 1 else null)
    }

    suspend fun playlists(page: Int): Page<Playlist, Int> {
        val found = get<PlaylistResponse>("playlists/public", "page" to "$page", "limit" to "25")
        return Page(found.data, if (found.meta.hasNext) page + 1 else null)
    }

    suspend fun topics(): List<Topic> =
        get<TopicResponse>("categories", "type" to "topic", "public" to "true").categories.orEmpty()

    suspend fun topicsOfClip(id: String): List<ClipTopic> = get<ClipTopicResponse>("clips/$id/topics").topics

    suspend fun categories(page: Int): Page<Category, Int> {
        val found = get<CategoryResponse>("games/trending", "page" to "$page", "limit" to "50")
        return Page(found.games.orEmpty(), if (found.hasMore) page + 1 else null)
    }

    /** The first page puts today's playlist and the featured ones above the public ones. */
    suspend fun playlistListings(page: Int): Page<PlaylistListing, Int> = coroutineScope {
        // The two extras are left out when they can't be read, and there isn't always one for today.
        val today = async {
            if (page > 1) return@async null
            try {
                get<Envelope<Playlist>>("playlists/today").data
            } catch (_: ApiError) {
                null
            }
        }
        val featured = async {
            if (page > 1) return@async emptyList()
            try {
                get<Envelope<List<Playlist>?>>("playlists/featured", "limit" to "10").data.orEmpty()
            } catch (_: ApiError) {
                emptyList()
            }
        }
        val public = playlists(page)
        val listings = listOfNotNull(today.await()).map { PlaylistListing("Playlist of the day", it) } +
            featured.await().map { PlaylistListing("Featured", it) } +
            public.items.map { PlaylistListing("Public playlists", it) }
        Page(listings.distinctBy { it.playlist.id }, public.next)
    }

    suspend fun creators(): List<CreatorListing> = coroutineScope {
        // Who is live is left out when it can't be read.
        val live = async {
            try {
                get<Envelope<List<LiveCreator>?>>("broadcasters/live", "limit" to "12").data.orEmpty()
            } catch (_: ApiError) {
                emptyList()
            }
        }
        val rails = get<CreatorResponse>("broadcasters/discover", "limit" to "12").data
        fun listed(heading: String, creators: List<Creator>) = creators.map { CreatorListing(heading, it) }
        val onAir = live.await().map {
            val name = it.userName ?: it.userLogin ?: it.broadcasterId
            val detail = listOfNotNull(count(it.viewerCount, "viewer"), it.streamTitle?.takeIf(String::isNotEmpty))
            CreatorListing("Live right now", Creator(it.broadcasterId, name, 0, null, null), detail.joinToString(" · "))
        }
        listed("Moving now", rails.trending) + listed("On the rise", rails.rising) + onAir +
            listed("Fresh faces", rails.new)
    }

    /** Editions from the days before [day], or the latest ones. The cursor is a day, like "2026-11-16". */
    suspend fun countdowns(day: String?): Page<CountdownEdition, String> {
        val found = get<CountdownResponse>("countdowns", *listOfNotNull(day?.let { "before" to it }).toTypedArray())
        return Page(found.data, found.meta.nextBefore)
    }

    suspend fun countdown(day: String, series: String): CountdownEdition =
        get<CountdownDetail>("countdowns/$day/$series").data

    suspend inline fun <reified T> get(path: String, vararg query: Pair<String, String>): T =
        decode(text(Method.GET, path, query = query))

    /** Sends [body] and reads the answer. The API names every field in snake_case. */
    suspend inline fun <reified T> send(
        method: Method, path: String, body: JsonObject? = null, vararg query: Pair<String, String>,
    ): T = decode(text(method, path, body, *query))

    /** Sends a request without the account, for the steps of signing in and out. */
    suspend inline fun <reified T> sendAnonymously(path: String, body: JsonObject): T =
        decode(load(request(Method.POST, path, body)))

    /** Sends a request and returns the answer as it came. Use this when only success matters. */
    suspend fun text(
        method: Method, path: String, body: JsonObject? = null, vararg query: Pair<String, String>,
    ): String {
        val request = request(method, path, body, *query)
        return authorized { load(request, it) }
    }

    /** A WebSocket to [path], signed in like any request. The server refuses one without an Origin. */
    suspend fun webSocket(path: String, listener: WebSocketListener): WebSocket {
        val url = baseUrl.newBuilder().addPathSegments(path).build()
        val request = Request.Builder().url(url).header("Origin", url.resolve("/").toString().trimEnd('/'))
        credentials.accessToken(::refresh)?.let { request.header("Authorization", "Bearer $it") }
        // It stays open for as long as the screen does, so only silence ends it.
        val patient = http.newBuilder().callTimeout(0, TimeUnit.SECONDS).pingInterval(30, TimeUnit.SECONDS).build()
        return patient.newWebSocket(request.build(), listener)
    }

    /** A POST that may take minutes, such as a video. Cancelling the caller cancels it. */
    suspend fun upload(path: String, body: RequestBody): String {
        val request = Request.Builder().url(baseUrl.newBuilder().addPathSegments(path).build()).post(body).build()
        val patient = http.newBuilder().callTimeout(0, TimeUnit.SECONDS)
            .writeTimeout(1, TimeUnit.MINUTES).readTimeout(5, TimeUnit.MINUTES).build()
        return authorized { load(request, it, patient) }
    }

    /** Runs [load] with the access token, and once more with a new one if the server refuses it. */
    private suspend fun authorized(load: suspend (String?) -> String): String {
        val token = credentials.accessToken(::refresh)
        try {
            return load(token)
        } catch (error: ApiError.Server) {
            if (error.status != 401) throw error
            if (token == null) throw ApiError.SignedOut
        }
        return load(credentials.renew(token, ::refresh))
    }

    private suspend fun refresh(token: String): Tokens =
        sendAnonymously("auth/refresh", buildJsonObject { put("refresh_token", token) })

    @PublishedApi
    internal fun request(method: Method, path: String, body: JsonObject?, vararg query: Pair<String, String>): Request {
        val url = baseUrl.newBuilder().addPathSegments(path)
        query.forEach { (name, value) -> url.addQueryParameter(name, value) }
        // OkHttp insists on a body for these, even an empty one.
        // A text body gets a charset, and rejecting a queue item answers 415 to anything but the plain type.
        val content = body?.toString()?.toByteArray()?.toRequestBody("application/json".toMediaType())
            ?: if (method == Method.GET || method == Method.DELETE) null else RequestBody.EMPTY
        return Request.Builder().url(url.build()).method(method.name, content).build()
    }

    @PublishedApi
    internal suspend fun load(request: Request, token: String? = null, client: OkHttpClient = http): String {
        val signed = if (token == null) request else request.newBuilder().header("Authorization", "Bearer $token").build()
        val (status, body) = try {
            client.newCall(signed).read()
        } catch (_: IOException) {
            throw ApiError.Offline
        }
        if (status !in 200..299) throw apiError(status, body)
        return body
    }

    @PublishedApi
    internal suspend inline fun <reified T> decode(text: String): T = withContext(Dispatchers.Default) {
        try {
            json.decodeFromString<T>(text)
        } catch (_: SerializationException) {
            throw ApiError.InvalidResponse
        }
    }

    companion object {
        fun live(context: Context) = public(Credentials(KeystoreStore(context)))

        /** Signed out unless [credentials] say otherwise. */
        fun public(credentials: Credentials = Credentials(MemoryStore())) = ApiClient(
            OkHttpClient.Builder().callTimeout(20, TimeUnit.SECONDS).build(),
            BuildConfig.API_BASE_URL.toHttpUrl(),
            credentials,
        )
    }
}

/** For what a screen can do without: null when it can't be loaded. */
suspend fun <T> orNull(load: suspend () -> T): T? = try {
    load()
} catch (_: ApiError) {
    null
}

/** Most answers wrap what was asked for in `data`. */
@Serializable
class Envelope<T>(val data: T)

/** One page of a list. The API sends null for some empty lists. */
@Serializable
class ListEnvelope<T>(val data: List<T>?, val meta: PageMeta?) {
    fun page(number: Int): Page<T, Int> = Page(data.orEmpty(), if (meta?.hasNext == true) number + 1 else null)
}

@OptIn(ExperimentalSerializationApi::class)
val json = Json {
    ignoreUnknownKeys = true
    explicitNulls = false
    namingStrategy = JsonNamingStrategy.SnakeCase
}

/** The API returns `{"error": "message", "code": ...}` or `{"error": {"code": ..., "message": ...}}`. */
private fun apiError(status: Int, body: String): ApiError {
    val parsed = try {
        json.parseToJsonElement(body) as? JsonObject
    } catch (_: SerializationException) {
        null
    }
    if (status == 429) return ApiError.RateLimited((parsed?.get("retry_after") as? JsonPrimitive)?.intOrNull)
    val error = parsed?.get("error")
    fun text(name: String) = ((error as? JsonObject)?.get(name) as? JsonPrimitive)?.contentOrNull
    return ApiError.Server(
        status,
        text("message") ?: (error as? JsonPrimitive)?.contentOrNull,
        text("code") ?: (parsed?.get("code") as? JsonPrimitive)?.contentOrNull,
    )
}

private suspend fun Call.read(): Pair<Int, String> = suspendCancellableCoroutine { continuation ->
    continuation.invokeOnCancellation { cancel() }
    enqueue(object : Callback {
        override fun onFailure(call: Call, e: IOException) = continuation.resumeWithException(e)

        override fun onResponse(call: Call, response: Response) =
            continuation.resumeWith(runCatching { response.use { it.code to it.body.string() } })
    })
}
