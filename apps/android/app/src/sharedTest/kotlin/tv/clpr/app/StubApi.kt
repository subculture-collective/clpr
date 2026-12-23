package tv.clpr.app

import java.io.IOException
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import okio.Buffer

/** One answer. A [route], like "POST clips/1/vote", answers only that request. It waits for [hold] to open. */
class Stub(val route: String?, val status: Int, val body: String, val hold: CountDownLatch? = null)

/**
 * Answers requests from [stubs]: first those for the request's route, otherwise those
 * without one. Both are used in order, and the last one that fits repeats. Status 0 means
 * no connection. Every row of a list asks for its clip's tags, so without a route of its
 * own that request gets none and isn't recorded.
 */
class StubApi(stubs: List<Stub>, account: Account? = null) {
    constructor(vararg responses: Pair<Int, String>) : this(responses.map { (status, body) -> Stub(null, status, body) })

    val requests = CopyOnWriteArrayList<HttpUrl>()

    /** Every request as "METHOD path", with its body when it has one. */
    val sent = CopyOnWriteArrayList<String>()
    val tokens = CopyOnWriteArrayList<String?>()
    private val left = stubs.toMutableList()

    val client = ApiClient(
        OkHttpClient.Builder().addInterceptor { chain ->
            val request = chain.request()
            val route = "${request.method} ${request.url.encodedPath.removePrefix("/api/v1/")}"
            if (rowTags.matches(route) && synchronized(left) { left.none { it.route == route } }) {
                return@addInterceptor answer(request, 200, """{"tags": []}""")
            }
            requests += request.url
            sent += listOf(route, request.text()).filter(String::isNotEmpty).joinToString(" ")
            tokens += request.header("Authorization")
            val stub = synchronized(left) {
                val wanted = route.takeIf { left.any { stub -> stub.route == route } }
                val fitting = left.filter { it.route == wanted }
                fitting.firstOrNull()?.also { if (fitting.size > 1) left -= it }
            } ?: Stub(route, 404, """{"error": "No stub for $route"}""")
            stub.hold?.await(30, TimeUnit.SECONDS)
            if (stub.status == 0) throw IOException("no connection")
            answer(request, stub.status, stub.body)
        }.build(),
        "https://clpr.test/api/v1".toHttpUrl(),
        Credentials(MemoryStore(account?.let { SavedSession("access", "refresh", Long.MAX_VALUE, it) })),
    )

    private val rowTags get() = Regex("GET clips/[^/]+/tags")

    private fun answer(request: Request, status: Int, body: String) = Response.Builder().request(request)
        .protocol(Protocol.HTTP_1_1).code(status).message("").body(body.toResponseBody()).build()

    private fun Request.text() = body?.let { Buffer().apply(it::writeTo).readUtf8() }.orEmpty()
}

val viewer = Account(
    "00000000-0000-4000-8000-000000000009", "viewer", "Fixture viewer", null, null, 12, "user", "member", "viewer@example.com",
)
const val VIEWER_JSON =
    """{"id": "00000000-0000-4000-8000-000000000009", "username": "viewer", "display_name": "Fixture viewer",
    "karma_points": 12, "role": "user", "account_type": "member", "email": "viewer@example.com"}"""

/** The first tab's answer, made from a shared clip list. */
fun feed(name: String = "clips-populated"): String = fixture(name)
    .replace("\"data\"", "\"clips\"").replace("\"meta\"", "\"pagination\"").replace("\"has_next\"", "\"has_more\"")

/** Reads a shared response from docs/openapi/mobile. */
fun fixture(name: String): String =
    checkNotNull(StubApi::class.java.getResource("/$name.json")) { "no fixture $name" }.readText()
