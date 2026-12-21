package tv.clpr.app

import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.isActive
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.setMain
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertNull
import org.junit.Before
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class SearchTest {
    @Before
    fun setUp() = Dispatchers.setMain(UnconfinedTestDispatcher())

    @After
    fun tearDown() = Dispatchers.resetMain()

    @Test
    fun searchesByTextOrSpokenPhrase() = runBlocking {
        val api = StubApi(200 to fixture("search-populated").replace("\"total_pages\": 1", "\"total_pages\": 2"))
        val page = api.client.search("a fixture", SearchScope.Said, 1)
        assertEquals("A fixture phrase", page.items.single().excerpt?.text)
        assertEquals(2, page.next)
        assertNull(api.client.search("x", SearchScope.Everything, 2).next)
        assertEquals("a fixture", api.requests[0].queryParameter("said"))
        assertEquals(null, api.requests[0].queryParameter("q"))
        assertEquals("x", api.requests[1].queryParameter("q"))
        assertEquals("clips", api.requests[1].queryParameter("type"))
    }

    @Test
    fun emphasizesOnlyTheMatches() {
        val clip = runBlocking { StubApi(200 to fixture("search-populated")).client.search("x", SearchScope.Said, 1) }.items.single()
        val excerpt = clip.excerpt!!
        assertEquals(listOf("fixture"), excerpt.spanStyles.map { excerpt.text.substring(it.start, it.end) })
        assertEquals("a b c", clip.copy(transcriptSnippet = "a\uE001 b \uE000c").excerpt?.text)
        assertNull(clip.copy(transcriptSnippet = "").excerpt)
    }

    @Test
    fun aNewSearchCancelsTheLastOne() {
        val model = SearchModel(StubApi(200 to fixture("search-empty")).client)
        model.submit()
        assertNull(model.results)
        model.edit("one")
        model.submit()
        val first = model.results!!
        model.choose(SearchScope.Said)
        assertFalse(first.viewModelScope.isActive)
        assertNotSame(first, model.results)
        model.edit("")
        assertNull(model.results)
    }
}
