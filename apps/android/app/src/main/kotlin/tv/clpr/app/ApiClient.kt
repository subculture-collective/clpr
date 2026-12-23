package tv.clpr.app

import android.content.Context
import java.io.IOException
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.Dispatchers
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

/**
 * One page of a list. [next] asks for the page after it; null on the last page.
 * [title] is the list's own name, when the response has one.
 */
data class Page<out Item, out Cursor>(val items: List<Item>, val next: Cursor?, val title: String? = null)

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
            ClipCollection.Kind.Topic -> {
                val found = get<TopicClips>("categories/${collection.id}/clips", "sort" to "hot", *paging)
                return Page(found.clips.orEmpty(), if (found.hasMore) page + 1 else null)
            }
            ClipCollection.Kind.Playlist -> {
                val found = get<PlaylistClips>("playlists/${collection.id}", *paging)
                return Page(found.data.clips.orEmpty(), if (found.meta.hasNext) page + 1 else null, found.data.title)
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

    suspend fun creators(): List<CreatorListing> {
        val rails = get<CreatorResponse>("broadcasters/discover", "limit" to "12").data
        return listOf("Moving now" to rails.trending, "On the rise" to rails.rising, "Fresh faces" to rails.new)
            .flatMap { (heading, creators) -> creators.map { CreatorListing(heading, it) } }
    }

    /** Editions from the days before [day], or the latest ones. The cursor is a day, like "2026-11-16". */
    suspend fun countdowns(day: String?): Page<CountdownEdition, String> {
        val found = get<CountdownResponse>("countdowns", *listOfNotNull(day?.let { "before" to it }).toTypedArray())
        return Page(found.data, found.meta.nextBefore)
    }

    suspend fun countdown(day: String, series: String): CountdownEdition =
        get<CountdownDetail>("countdowns/$day/$series").data

    suspend fun search(text: String, scope: SearchScope, page: Int): Page<Clip, Int> {
        val found = get<SearchResponse>(
            "search", scope.parameter to text, "type" to "clips", "page" to "$page", "limit" to "20",
        )
        return Page(found.results.clips, if (page < found.meta.totalPages) page + 1 else null)
    }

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
        val content = body?.toString()?.toRequestBody("application/json".toMediaType())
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
        fun live(context: Context) = ApiClient(
            OkHttpClient.Builder().callTimeout(20, TimeUnit.SECONDS).build(),
            BuildConfig.API_BASE_URL.toHttpUrl(),
            Credentials(KeystoreStore(context)),
        )
    }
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
