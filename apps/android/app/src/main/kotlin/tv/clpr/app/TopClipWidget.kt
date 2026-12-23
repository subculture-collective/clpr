package tv.clpr.app

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.view.View
import android.widget.RemoteViews
import androidx.core.net.toUri
import coil3.SingletonImageLoader
import coil3.request.ImageRequest
import coil3.request.allowHardware
import coil3.toBitmap
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

/** Today's top clip on the home screen. How often it is asked for is in res/xml/top_clip_widget.xml. */
class TopClipWidget : AppWidgetProvider() {
    /** Runs before the first [onUpdate], so that a tap opens the app while there is no clip yet. */
    override fun onEnabled(context: Context) {
        val empty = topClipViews(context, context.getString(R.string.see_top_clip))
        AppWidgetManager.getInstance(context).updateAppWidget(ComponentName(context, javaClass), empty)
    }

    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        val work = goAsync()
        CoroutineScope(Dispatchers.IO).launch {
            try {
                // Android stops a receiver after ten seconds.
                withTimeoutOrNull(9.seconds) { manager.updateAppWidget(ids, loadTopClip(context)) }
            } catch (_: ApiError) {
                // The clip that is there stays until the next hour.
            } finally {
                work.finish()
            }
        }
    }
}

/** The top clip of the past day, or null when there is none. Mature clips are never on the home screen. */
suspend fun ApiClient.topClipToday(): Clip? {
    val choice = FeedChoice(sort = FeedChoice.Sort.Top, timeframe = FeedChoice.Timeframe.Day, hidesMature = true)
    return feed(choice, null).items.firstOrNull()
}

private suspend fun loadTopClip(context: Context): RemoteViews {
    val clip = ApiClient.public().topClipToday()
        ?: return topClipViews(context, context.getString(R.string.no_clips_today))
    val request = ImageRequest.Builder(context).data(clip.thumbnailUrl).size(640, 360).allowHardware(false).build()
    val picture = SingletonImageLoader.get(context).execute(request).image?.toBitmap()
    return topClipViews(context, clip.title, clip, picture)
}

fun topClipViews(context: Context, title: String, clip: Clip? = null, picture: Bitmap? = null) =
    RemoteViews(context.packageName, R.layout.top_clip_widget).apply {
        setTextViewText(R.id.title, title)
        setTextViewText(R.id.channel, clip?.broadcasterName)
        setViewVisibility(R.id.channel, if (clip == null) View.GONE else View.VISIBLE)
        setImageViewBitmap(R.id.picture, picture)
        val open = Intent(context, MainActivity::class.java)
        if (clip != null) open.setAction(Intent.ACTION_VIEW).setData("https://clpr.tv/clip/${clip.id}".toUri())
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        setOnClickPendingIntent(android.R.id.background, PendingIntent.getActivity(context, 0, open, flags))
    }
