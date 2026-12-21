package tv.clpr.app

import java.io.IOException
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNamingStrategy
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull
import okhttp3.Call
import okhttp3.Callback
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response

sealed class ApiError : Exception() {
    data object Offline : ApiError() { private fun readResolve(): Any = Offline }
    data object InvalidResponse : ApiError() { private fun readResolve(): Any = InvalidResponse }
    data class RateLimited(val retryAfter: Int?) : ApiError()
    data class Server(val status: Int, override val message: String?) : ApiError()
}

/** One page of a list. [next] asks for the page after it; null on the last page. */
data class Page<out Item, out Cursor>(val items: List<Item>, val next: Cursor?)

/** The public CLPR API. OkHttp keeps no cookies unless told to. */
class ApiClient(private val http: OkHttpClient, private val baseUrl: HttpUrl) {
    suspend fun clips(page: Int): Page<Clip, Int> {
        val found = get<ClipResponse>("clips", "sort" to "hot", "page" to "$page", "limit" to "25")
        return Page(found.data, if (found.meta.hasNext) page + 1 else null)
    }

    suspend fun clip(id: String): Clip = get<ClipDetailResponse>("clips/$id").data

    suspend fun search(text: String, scope: SearchScope, page: Int): Page<Clip, Int> {
        val found = get<SearchResponse>(
            "search", scope.parameter to text, "type" to "clips", "page" to "$page", "limit" to "20",
        )
        return Page(found.results.clips, if (page < found.meta.totalPages) page + 1 else null)
    }

    private suspend inline fun <reified T> get(path: String, vararg query: Pair<String, String>): T {
        val url = baseUrl.newBuilder().addPathSegments(path)
        query.forEach { (name, value) -> url.addQueryParameter(name, value) }
        val (status, body) = try {
            http.newCall(Request.Builder().url(url.build()).build()).read()
        } catch (_: IOException) {
            throw ApiError.Offline
        }
        return withContext(Dispatchers.Default) {
            if (status !in 200..299) throw apiError(status, body)
            try {
                json.decodeFromString<T>(body)
            } catch (_: SerializationException) {
                throw ApiError.InvalidResponse
            }
        }
    }

    companion object {
        fun live() = ApiClient(
            OkHttpClient.Builder().callTimeout(20, TimeUnit.SECONDS).build(),
            BuildConfig.API_BASE_URL.toHttpUrl(),
        )
    }
}

@OptIn(ExperimentalSerializationApi::class)
private val json = Json {
    ignoreUnknownKeys = true
    explicitNulls = false
    namingStrategy = JsonNamingStrategy.SnakeCase
}

/** The API returns `{"error": "message"}` or `{"error": {"code": ..., "message": ...}}`. */
private fun apiError(status: Int, body: String): ApiError {
    val parsed = try {
        json.parseToJsonElement(body) as? JsonObject
    } catch (_: SerializationException) {
        null
    }
    if (status == 429) return ApiError.RateLimited((parsed?.get("retry_after") as? JsonPrimitive)?.intOrNull)
    val error = parsed?.get("error")
    val message = (error as? JsonObject)?.get("message") ?: error
    return ApiError.Server(status, (message as? JsonPrimitive)?.contentOrNull)
}

private suspend fun Call.read(): Pair<Int, String> = suspendCancellableCoroutine { continuation ->
    continuation.invokeOnCancellation { cancel() }
    enqueue(object : Callback {
        override fun onFailure(call: Call, e: IOException) = continuation.resumeWithException(e)

        override fun onResponse(call: Call, response: Response) =
            continuation.resumeWith(runCatching { response.use { it.code to it.body.string() } })
    })
}
