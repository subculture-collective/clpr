package tv.clpr.app

import android.annotation.SuppressLint
import android.graphics.Color
import android.view.ViewGroup
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.max
import androidx.compose.ui.unit.min
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.compose.LifecycleResumeEffect
import okhttp3.HttpUrl.Companion.toHttpUrl

/** The page that holds Twitch's player. Twitch only accepts a parent site on HTTPS. */
private const val PLAYER_PAGE = "https://clpr.tv/"

/** The largest player that fits [area], or null when Twitch's 400 by 300 minimum doesn't. */
fun twitchPlayerSize(area: DpSize): DpSize? {
    if (area.width < 400.dp || area.height < 300.dp) return null
    return DpSize(area.width, min(area.height, max(300.dp, area.width * 9 / 16)))
}

fun twitchPlayerHtml(clipId: String): String {
    val source = "https://clips.twitch.tv/embed".toHttpUrl().newBuilder()
        .addQueryParameter("clip", clipId)
        .addQueryParameter("parent", PLAYER_PAGE.toHttpUrl().host)
        .addQueryParameter("autoplay", "true")
        .addQueryParameter("muted", "false")
        .build().toString().replace("&", "&amp;")
    return """
        <!doctype html>
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>html, body { margin: 0; height: 100%; background: #000 }
        iframe { display: block; width: 100%; height: 100%; border: 0 }</style>
        <iframe src="$source" title="Twitch clip player" allow="autoplay; fullscreen" allowfullscreen></iframe>
    """.trimIndent()
}

/**
 * Twitch's own clip player in a web view. Nothing may be drawn over it.
 * It pauses while the app is in the background and stops when it leaves the screen.
 */
@SuppressLint("SetJavaScriptEnabled")
@Composable
fun TwitchPlayer(clipId: String, onFailure: () -> Unit, modifier: Modifier = Modifier) {
    val uriHandler = LocalUriHandler.current
    val currentOnFailure by rememberUpdatedState(onFailure)
    var webView by remember { mutableStateOf<WebView?>(null) }
    AndroidView(
        factory = { context ->
            WebView(context).apply {
                // The default, wrap content, makes the page 0 pixels tall and Twitch won't start the clip.
                layoutParams = ViewGroup.LayoutParams(MATCH_PARENT, MATCH_PARENT)
                setBackgroundColor(Color.BLACK)
                settings.javaScriptEnabled = true
                settings.domStorageEnabled = true
                // The person already tapped Play on the poster.
                settings.mediaPlaybackRequiresUserGesture = false
                webViewClient = PlayerClient({ currentOnFailure() }, uriHandler::openUri)
                loadDataWithBaseURL(PLAYER_PAGE, twitchPlayerHtml(clipId), "text/html", null, null)
                webView = this
            }
        },
        modifier = modifier,
        onRelease = WebView::destroy,
    )
    LifecycleResumeEffect(webView) {
        webView?.onResume()
        onPauseOrDispose { webView?.onPause() }
    }
}

private class PlayerClient(private val onFailure: () -> Unit, private val openUrl: (String) -> Unit) : WebViewClient() {
    /** Links leave the app; only the player itself loads here. */
    override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
        if (!request.isForMainFrame) return false
        if (request.url.scheme == "https") openUrl(request.url.toString())
        return true
    }

    override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) =
        failIfPlayer(request)

    override fun onReceivedHttpError(view: WebView, request: WebResourceRequest, response: WebResourceResponse) =
        failIfPlayer(request)

    /** Without this, a crash in the web view would close the app. */
    override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
        onFailure()
        return true
    }

    private fun failIfPlayer(request: WebResourceRequest) {
        if (request.url.host == "clips.twitch.tv" && request.url.path == "/embed") onFailure()
    }
}
