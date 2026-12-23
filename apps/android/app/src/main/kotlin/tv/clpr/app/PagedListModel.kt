package tv.clpr.app

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch

/**
 * Loads a list one page at a time. It outlives rotation, and leaving the screen
 * for good cancels its requests. [fetch] receives null for the first page, and
 * [id] says which items are the same one.
 */
class PagedListModel<Item, Cursor : Any>(
    val id: (Item) -> String,
    private val fetch: suspend (Cursor?) -> Page<Item, Cursor>,
) : ViewModel() {
    /** Null until the first page arrives. */
    var items by mutableStateOf<List<Item>?>(null)
        private set
    /** Why there is nothing to show. */
    var error by mutableStateOf<ApiError?>(null)
        private set
    var refreshError by mutableStateOf<ApiError?>(null)
        private set
    var pagingError by mutableStateOf<ApiError?>(null)
        private set
    /** The page to request next, or null at the end of the list. */
    var next by mutableStateOf<Cursor?>(null)
        private set
    var isRefreshing by mutableStateOf(false)
        private set

    private var job: Job? = null

    init {
        reload()
    }

    /** Loads the first page. Items already on screen stay there if it fails. */
    fun reload() {
        isRefreshing = items != null
        error = null
        request(null, onError = { if (items == null) error = it else refreshError = it }) { page ->
            items = page.items
            next = page.next
            refreshError = null
            pagingError = null
        }
    }

    /** Starts over, for a new order or filter. */
    fun restart() {
        items = null
        next = null
        reload()
    }

    /** Changes what is shown after something the person did. */
    fun update(change: (List<Item>) -> List<Item>) {
        items = items?.let(change)
    }

    fun loadNextPage() {
        // A refresh replaces the list, so it wins over the page after the old one.
        if (job?.isActive == true) return
        val cursor = next ?: return
        pagingError = null
        request(cursor, onError = { pagingError = it }) { page ->
            // The ranking moves between requests, so an item can appear on two pages.
            val seen = items.orEmpty().map(id).toSet()
            items = items.orEmpty() + page.items.filter { id(it) !in seen }
            next = page.next
        }
    }

    private fun request(cursor: Cursor?, onError: (ApiError) -> Unit, onPage: (Page<Item, Cursor>) -> Unit) {
        job?.cancel()
        job = viewModelScope.launch {
            try {
                onPage(fetch(cursor))
            } catch (error: ApiError) {
                onError(error)
            }
            isRefreshing = false
        }
    }
}

/** A list with an order or a filter. Another [choice] starts it over. */
class ChoiceListModel<Choice, Item, Cursor : Any>(
    initial: Choice, id: (Item) -> String, fetch: suspend (Choice, Cursor?) -> Page<Item, Cursor>,
) : ViewModel() {
    var choice by mutableStateOf(initial)
        private set
    val list = PagedListModel(id) { cursor: Cursor? -> fetch(choice, cursor) }

    fun choose(next: Choice) {
        if (next == choice) return
        choice = next
        list.restart()
    }

    override fun onCleared() = list.viewModelScope.cancel()
}

/** The page was removed or never existed, so trying again won't help. */
val ApiError.isMissing get() = this is ApiError.Server && status == 404

private val ApiError.isForbidden get() = this is ApiError.Server && status == 403

/** [items] is lowercase and plural. */
fun ApiError.title(items: String) = when {
    isMissing -> "Page unavailable"
    this is ApiError.Offline -> "You're offline"
    this is ApiError.SignedOut -> "You're signed out"
    this is ApiError.RateLimited -> "Too many requests"
    isForbidden -> "Not allowed"
    else -> "${items.replaceFirstChar(Char::uppercase)} are unavailable"
}

val ApiError.advice
    get() = when {
        isMissing -> "It was removed or is no longer public."
        this is ApiError.Offline -> "Check your connection and try again."
        this is ApiError.SignedOut -> "Sign in from the You tab and try again."
        this is ApiError.RateLimited && retryAfter != null -> "Try again in $retryAfter seconds."
        this is ApiError.Server && code == "MFA_REQUIRED" ->
            "Turn on two-factor sign-in on clpr.tv, then try again."
        isForbidden -> "This account can't do that."
        else -> "Try again in a moment."
    }
