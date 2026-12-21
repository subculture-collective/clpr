package tv.clpr.app

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.setMain
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class PagedListModelTest {
    @Before
    fun setUp() = Dispatchers.setMain(UnconfinedTestDispatcher())

    @After
    fun tearDown() = Dispatchers.resetMain()

    @Test
    fun appendsPagesWithoutRepeatingItems() {
        val model = model({ Page(listOf("a", "b"), 2) }, { Page(listOf("b", "c"), null) })
        assertEquals(2, model.next)
        model.loadNextPage()
        assertEquals(listOf("a", "b", "c"), model.items)
        assertNull(model.next)
    }

    @Test
    fun aFailedFirstLoadCanRecover() {
        val model = model({ throw ApiError.Offline }, { Page(listOf("a"), null) })
        assertEquals(ApiError.Offline, model.error)
        model.reload()
        assertNull(model.error)
        assertEquals(listOf("a"), model.items)
    }

    @Test
    fun aFailedRefreshKeepsTheItems() {
        val model = model({ Page(listOf("a"), null) }, { throw ApiError.Offline })
        model.reload()
        assertEquals(listOf("a"), model.items)
        assertEquals(ApiError.Offline, model.refreshError)
        assertFalse(model.isRefreshing)
    }

    @Test
    fun aFailedPageCanBeRetried() {
        val model = model({ Page(listOf("a"), 2) }, { throw ApiError.RateLimited(5) }, { Page(listOf("b"), null) })
        model.loadNextPage()
        assertEquals(ApiError.RateLimited(5), model.pagingError)
        assertEquals(2, model.next)
        model.loadNextPage()
        assertEquals(listOf("a", "b"), model.items)
        assertNull(model.pagingError)
    }

    @Test
    fun aRefreshCancelsThePageBeingLoaded() {
        val slow = CompletableDeferred<Page<String, Int>>()
        val model = model({ Page(listOf("a"), 2) }, { slow.await() }, { Page(listOf("new"), null) })
        model.loadNextPage()
        model.reload()
        slow.complete(Page(listOf("old"), null))
        assertEquals(listOf("new"), model.items)
        assertFalse(model.isRefreshing)
    }

    @Test
    fun explainsErrors() {
        assertEquals("Clips are unavailable", ApiError.Server(500, null).title("clips"))
        assertEquals("Try again in 5 seconds.", ApiError.RateLimited(5).advice)
        assertTrue(ApiError.Server(404, null).isMissing)
    }

    private fun model(vararg pages: suspend () -> Page<String, Int>): PagedListModel<String, Int> {
        val queue = ArrayDeque(pages.toList())
        return PagedListModel({ it }) { queue.removeFirst()() }
    }
}
