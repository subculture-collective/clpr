package tv.clpr.app

import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class CardTest {
    @Test
    fun ordersATopicAndListsItsCategories() = runBlocking {
        val clips = fixture("topic-clips")
        val api = StubApi(200 to clips, 200 to clips, 200 to """{"games": null, "has_more": false}""")
        api.client.topicClips("fixture-topic", CategorySort.Top, FeedChoice.Timeframe.All, 2)
        api.client.topicClips("fixture-topic", CategorySort.New, FeedChoice.Timeframe.Week, 1)
        assertTrue(api.client.topicGames("fixture-topic").isEmpty())
        assertEquals(
            listOf("sort=top&page=2&limit=25&timeframe=all", "sort=new&page=1&limit=25", "limit=10"),
            api.requests.map { it.query },
        )
        assertEquals("/api/v1/categories/fixture-topic/games", api.requests.last().encodedPath)
    }
}
