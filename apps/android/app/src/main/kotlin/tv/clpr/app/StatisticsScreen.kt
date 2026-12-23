package tv.clpr.app

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import java.text.DateFormat
import java.text.NumberFormat
import java.util.Date
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope

private class Numbers(val statistics: Statistics?, val reputation: Reputation)

@Composable
fun StatisticsScreen(api: ApiClient, onBack: () -> Unit) = Screen("Your statistics", onBack) { modifier ->
    val account = LocalSession.current.account ?: return@Screen
    val model = viewModel {
        LoadedModel {
            coroutineScope {
                val statistics = async { api.statistics() }
                Numbers(statistics.await(), api.reputation(account.id))
            }
        }
    }
    Loaded(model, "statistics", modifier) { numbers ->
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(bottom = 16.dp)) {
            val reputation = numbers.reputation
            SectionTitle("Reputation")
            Numbers(
                "Rank" to reputation.rank,
                "Uppies" to number(reputation.karmaPoints),
                "Trust score" to number(reputation.trustScore),
                "Engagement" to number(reputation.engagementScore),
            )
            SectionTitle("Badges")
            val badges = reputation.badges.orEmpty()
            if (badges.isEmpty()) Note("No badges yet.")
            badges.forEach { badge ->
                Row(
                    Modifier.fillMaxWidth().padding(16.dp, 8.dp).semantics(mergeDescendants = true) {},
                    Arrangement.spacedBy(12.dp),
                ) {
                    Text(badge.icon, Modifier.clearAndSetSemantics {}, style = Theme.title)
                    Column {
                        Text(badge.name, color = Theme.textPrimary, style = Theme.title)
                        Text(badge.description, color = Theme.textSecondary, style = Theme.body)
                    }
                }
            }
            HorizontalDivider(color = Theme.border)
            SectionTitle("Activity")
            val statistics = numbers.statistics
            if (statistics == null) {
                Note("No statistics yet. Your activity shows here once it's recorded.")
            } else {
                Numbers(
                    "Clips upvoted" to number(statistics.clipsUpvoted),
                    "Clips downvoted" to number(statistics.clipsDownvoted),
                    "Comments" to number(statistics.commentsPosted),
                    "Clips saved" to number(statistics.clipsFavorited),
                    "Searches" to number(statistics.searchesPerformed),
                    "Days active" to number(statistics.daysActive),
                    "Uppies earned" to number(statistics.totalKarmaEarned),
                    "Last active" to (statistics.lastActiveAt?.let {
                        DateFormat.getDateInstance(DateFormat.MEDIUM).format(Date(it.toEpochMilliseconds()))
                    } ?: "Never"),
                )
            }
        }
    }
}

private fun number(value: Int) = NumberFormat.getIntegerInstance().format(value)

@Composable
private fun Numbers(vararg numbers: Pair<String, String>) {
    Column(Modifier.padding(16.dp, 4.dp, 16.dp, 8.dp), Arrangement.spacedBy(8.dp)) {
        numbers.forEach { (name, value) -> Total(name, value) }
    }
}

@Composable
private fun Note(text: String) = Text(text, Modifier.padding(16.dp, 4.dp, 16.dp, 8.dp), Theme.textSecondary, style = Theme.body)
