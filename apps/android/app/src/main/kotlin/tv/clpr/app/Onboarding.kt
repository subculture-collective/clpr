package tv.clpr.app

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject

/** The three things to pick after signing in for the first time, as on the website. */
enum class OnboardingStep(val title: String, val detail: String, val field: String) {
    Creators("Who do you watch?", "Follow the ones you'd watch more of.", "followed_creators"),
    Topics("Pick some topics", "The stuff you'd stop scrolling for.", "preferred_topics"),
    Tags("Pick some tags", "Tags say what kind of clip it is. Take the ones you like.", "preferred_tags"),
}

/** The API refuses more than this from one step. */
const val MOST_PER_STEP = 10

/** [id] is what the API is told: a creator's ID, a topic's slug or a tag's ID. */
class OnboardingOption(val id: String, val title: String, val detail: String? = null, val picture: String? = null)

@Serializable
private class OnboardingState(val onboardingCompleted: Boolean)

suspend fun ApiClient.needsOnboarding(): Boolean =
    !get<OnboardingState>("recommendations/preferences").onboardingCompleted

suspend fun ApiClient.onboardingOptions(step: OnboardingStep): List<OnboardingOption> = when (step) {
    OnboardingStep.Creators -> get<CreatorResponse>("broadcasters/discover", "limit" to "12").data.let { rails ->
        (rails.trending + rails.rising + rails.new).distinctBy { it.broadcasterId }.take(18).map {
            OnboardingOption(
                it.broadcasterId, it.broadcasterName, it.twitchCategoryName ?: "Twitch creator", it.latestClipThumbnail,
            )
        }
    }
    OnboardingStep.Topics -> get<TopicResponse>("categories", "featured" to "true").categories.orEmpty()
        .map { OnboardingOption(it.slug, it.name, it.description) }
    OnboardingStep.Tags -> get<TagResponse>("tags", "sort" to "popularity", "limit" to "24").tags.orEmpty()
        .mapNotNull { tag -> tag.id?.let { OnboardingOption(it, tag.label) } }
}

/** Follows the creators, then saves the picks for the recommendations. */
suspend fun ApiClient.completeOnboarding(picks: Map<OnboardingStep, List<String>>) {
    picks[OnboardingStep.Creators].orEmpty().forEach { followCreator(it, true) }
    text(
        Method.POST, "recommendations/onboarding",
        buildJsonObject { OnboardingStep.entries.forEach { put(it.field, JsonArray(picks[it].orEmpty().map(::JsonPrimitive))) } },
    )
}
