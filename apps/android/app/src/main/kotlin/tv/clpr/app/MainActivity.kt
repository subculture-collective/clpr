package tv.clpr.app

import android.graphics.Color
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.rememberNavController
import kotlinx.serialization.Serializable

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val bars = SystemBarStyle.dark(Color.TRANSPARENT)
        enableEdgeToEdge(bars, bars)
        setContent { ClprApp(api) }
    }

    private companion object {
        val api by lazy(ApiClient::live)
    }
}

@Serializable
private data object Feed

@Composable
fun ClprApp(api: ApiClient) = Theme {
    NavHost(rememberNavController(), startDestination = Feed) {
        composable<Feed> { FeedScreen(api) }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun FeedScreen(api: ApiClient) {
    Scaffold(
        topBar = { TopAppBar(title = { Text("Hot clips", Modifier.semantics { heading() }, style = Theme.rank) }) },
    ) { padding ->
        PagedList(
            viewModel { PagedListModel(Clip::id) { page: Int? -> api.clips(page ?: 1) } },
            ListCopy("clips", "No clips yet", "Pull down to check again."),
            Modifier.padding(padding),
        ) { index, clip -> ClipRow(clip, rank = index + 1) }
    }
}
