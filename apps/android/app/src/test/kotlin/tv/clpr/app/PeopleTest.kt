package tv.clpr.app

import kotlin.time.Clock
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class PeopleTest {
    private fun item(link: String?) =
        InboxItem("note", "reply", "Title", "", link, false, Clock.System.now(), null)

    @Test
    fun opensWhatANotificationIsAbout() {
        val clip = "00000000-0000-4000-8000-000000000001"
        val cases = mapOf(
            "/clip/$clip" to InboxItem.Destination.Screen(ClipRoute(clip)),
            "/clips/$clip#comment-2" to InboxItem.Destination.Screen(ClipRoute(clip)),
            "/user/friend" to InboxItem.Destination.Screen(UserRoute("friend")),
            "/profile" to InboxItem.Destination.Screen(UserRoute("viewer")),
            "/submissions" to InboxItem.Destination.Screen(SubmissionsRoute),
            "https://example.com/a" to InboxItem.Destination.Web("https://example.com/a"),
            "//example.com/a" to null,
            "javascript:alert(1)" to null,
        )
        cases.forEach { (link, expected) -> assertEquals(link, expected, item(link).destination("viewer")) }
    }

    @Test
    fun linksOnlyWebAddressesFromAProfile() {
        val links = SocialLinks.parse(
            """{"website": "javascript:alert(1)", "twitch": "@friend", "youtube": "https://youtube.com/c/friend",
            "discord": "friend#1"}""",
        ).listed
        assertEquals(listOf("Website", "Twitch", "YouTube", "Discord"), links.map { it.name })
        assertEquals(
            listOf(null, "https://www.twitch.tv/friend", "https://youtube.com/c/friend", null), links.map { it.url },
        )
        assertTrue(SocialLinks.parse("not json").listed.isEmpty())
    }

    @Test
    fun savesPreferencesWithEveryKeyItWasGiven() = runBlocking {
        val api = StubApi(200 to """{"email_digest": "daily", "email_enabled": false}""", 200 to "{}")
        val found = api.client.notificationPreferences()
        api.client.updateNotificationPreferences(JsonObject(found + ("email_enabled" to JsonPrimitive(true))))
        assertEquals(
            """PUT notifications/preferences {"email_digest":"daily","email_enabled":true}""", api.sent.last(),
        )
    }

    @Test
    fun pagesNotificationsAndProfileClips() = runBlocking {
        val api = StubApi(200 to """{"notifications": null, "has_more": false}""", 200 to """{"data": null}""")
        val found = api.client.notifications(InboxFilter.Unread, 2)
        assertTrue(found.items.isEmpty() && found.next == null)
        assertEquals("filter=unread&page=2&limit=20", api.requests.last().query)
        api.client.clips("someone", ProfileList.Upvoted, 1)
        assertEquals("GET users/someone/upvoted", api.sent.last())
    }

    @Test
    fun replacesTheProfileAndItsLinks() = runBlocking {
        val api = StubApi(200 to "{}")
        api.client.updateProfile("Viewer", "")
        assertEquals("""PUT users/me/profile {"display_name":"Viewer","bio":""}""", api.sent.last())
        api.client.updateSocialLinks(SocialLinks(twitch = "viewer"))
        assertEquals("""PUT users/me/social-links {"twitch":"viewer"}""", api.sent.last())
    }
}
