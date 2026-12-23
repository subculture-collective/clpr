package tv.clpr.app

import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** Settings, statistics and interests. */
class SettingsTest {
    @Test
    fun hasNoStatisticsUntilTheServerRecordsSome() = runBlocking {
        val api = StubApi(404 to """{"error": "user statistics not found"}""")
        assertNull(api.client.statistics())
    }

    @Test
    fun readsAnAccountWithNothingRecorded() = runBlocking {
        val api = StubApi(
            200 to """{"karma_points": 0, "rank": "Member", "trust_score": 0, "engagement_score": 0, "badges": null}""",
            200 to """{"preferred_topics": null, "preferred_tags": null, "onboarding_completed": false}""",
            200 to """{"devices": null}""",
        )
        assertNull(api.client.reputation("a").badges)
        assertNull(api.client.interests().preferredTopics)
        assertEquals(emptyList<TrustedDevice>(), api.client.trustedDevices())
    }

    @Test
    fun followsChosenCreatorsBeforeFinishingOnboarding() = runBlocking {
        val api = StubApi(200 to "{}", 200 to "{}")
        api.client.finishOnboarding(listOf("42"), emptyList(), listOf("t1"))
        assertEquals(
            listOf(
                "POST broadcasters/42/follow",
                """POST recommendations/onboarding {"followed_creators":["42"],"preferred_topics":[],""" +
                    """"preferred_tags":["t1"]}""",
            ),
            api.sent,
        )
    }

    @Test
    fun offersWhatIsAlreadyChosen() {
        val tags = (1..30).map { ClipTag("Tag $it", "tag-$it", null, null, id = "$it") }
        val offered = tagsToChoose(tags, listOf("2", "29", "gone")).map { it.id }
        assertEquals((1..24).map { "$it" } + "29", offered)
    }
}
