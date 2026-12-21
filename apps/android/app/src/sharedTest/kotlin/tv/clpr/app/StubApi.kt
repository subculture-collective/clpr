package tv.clpr.app

import java.io.IOException
import java.util.concurrent.CopyOnWriteArrayList
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody

/** Answers requests in order from (status, body) pairs; the last one repeats. Status 0 means no connection. */
class StubApi(vararg responses: Pair<Int, String>) {
    val requests = CopyOnWriteArrayList<HttpUrl>()
    private val queue = ArrayDeque(responses.toList())

    val client = ApiClient(
        OkHttpClient.Builder().addInterceptor { chain ->
            requests += chain.request().url
            val (status, body) = synchronized(queue) { if (queue.size > 1) queue.removeFirst() else queue.first() }
            if (status == 0) throw IOException("no connection")
            Response.Builder().request(chain.request()).protocol(Protocol.HTTP_1_1)
                .code(status).message("").body(body.toResponseBody()).build()
        }.build(),
        "https://clpr.test/api/v1".toHttpUrl(),
    )
}

/** Reads a shared response from docs/openapi/mobile. */
fun fixture(name: String): String =
    checkNotNull(StubApi::class.java.getResource("/$name.json")) { "no fixture $name" }.readText()
