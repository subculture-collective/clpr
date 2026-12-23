// Package search holds Clpr's search HTTP handler and its PostgreSQL
// repository. It imports only the models and utils leaf packages, metrics and
// third-party libraries, so the same code can be built on its own (for example
// for js/wasm) as well as served by cmd/api.
package search

import (
	"context"
	"errors"
	"fmt"
	"net/http"
	"strings"
	"time"
	"unicode/utf8"

	"git.subcult.tv/subculture-collective/clpr/internal/models"
	"git.subcult.tv/subculture-collective/clpr/pkg/metrics"
	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
)

// Handler handles search-related requests
type Handler struct {
	searchRepo          *Repository
	openSearchService   OpenSearchProvider
	hybridSearchService HybridSearchProvider
	useOpenSearch       bool
	useHybridSearch     bool

	// AddReactions fills in the viewer's own vote and save on the found clips. Optional.
	AddReactions func(ctx context.Context, clips []models.Clip, viewer *uuid.UUID)
}

// OpenSearchProvider defines the subset of methods needed from the OpenSearch service.
type OpenSearchProvider interface {
	Search(ctx context.Context, req *models.SearchRequest) (*models.SearchResponse, error)
	GetSuggestions(ctx context.Context, query string, limit int) ([]models.SearchSuggestion, error)
}

// HybridSearchProvider defines the interface required for hybrid search operations.
type HybridSearchProvider interface {
	Search(ctx context.Context, req *models.SearchRequest) (*models.SearchResponse, error)
	SearchWithScores(ctx context.Context, req *models.SearchRequest) (*models.SearchResponseWithScores, error)
}

// NewHandler creates a new Handler with PostgreSQL FTS
func NewHandler(searchRepo *Repository) *Handler {
	return &Handler{
		searchRepo:      searchRepo,
		useOpenSearch:   false,
		useHybridSearch: false,
	}
}

// NewHandlerWithOpenSearch creates a new Handler with OpenSearch
func NewHandlerWithOpenSearch(searchRepo *Repository, openSearchService OpenSearchProvider) *Handler {
	return &Handler{
		searchRepo:        searchRepo,
		openSearchService: openSearchService,
		useOpenSearch:     true,
		useHybridSearch:   false,
	}
}

// NewHandlerWithOpenSearchProvider allows injecting a custom OpenSearch provider (useful for testing)
func NewHandlerWithOpenSearchProvider(searchRepo *Repository, provider OpenSearchProvider) *Handler {
	return &Handler{
		searchRepo:        searchRepo,
		openSearchService: provider,
		useOpenSearch:     provider != nil,
		useHybridSearch:   false,
	}
}

// NewHandlerWithHybridSearch creates a new Handler with hybrid BM25 + vector search
func NewHandlerWithHybridSearch(searchRepo *Repository, hybridSearchService HybridSearchProvider) *Handler {
	return &Handler{
		searchRepo:          searchRepo,
		hybridSearchService: hybridSearchService,
		useOpenSearch:       false,
		useHybridSearch:     true,
	}
}

// NewHandlerWithHybridProvider allows injecting a custom hybrid search provider (useful for testing)
func NewHandlerWithHybridProvider(searchRepo *Repository, hybridProvider HybridSearchProvider) *Handler {
	return &Handler{
		searchRepo:          searchRepo,
		hybridSearchService: hybridProvider,
		useOpenSearch:       false,
		useHybridSearch:     hybridProvider != nil,
	}
}

// parseIntQueryParam safely parses an integer query parameter with default value and bounds
func parseIntQueryParam(c *gin.Context, key string, defaultValue, min, max int) int {
	valueStr := c.Query(key)
	if valueStr == "" {
		return defaultValue
	}

	var value int
	if _, err := fmt.Sscanf(valueStr, "%d", &value); err != nil {
		return defaultValue
	}

	if value < min || value > max {
		return defaultValue
	}

	return value
}

// Search handles universal search requests
// GET /api/v1/search
func (h *Handler) Search(c *gin.Context) {
	var req models.SearchRequest

	// Bind query parameters
	if err := bindSearchQuery(c.Request.URL.Query(), &req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{
			"error": "Invalid query parameters",
		})
		return
	}
	req.SyncTwitchCategoryAliases()

	// Validate and set defaults
	if err := h.validateAndSetDefaults(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{
			"error": err.Error(),
		})
		return
	}

	// Perform search using hybrid search, OpenSearch, or PostgreSQL fallback
	var results *models.SearchResponse
	var err error
	var usedFallback bool
	var failoverReason string
	var fallbackStartTime time.Time

	if h.useHybridSearch && h.hybridSearchService != nil {
		// Use hybrid BM25 + vector similarity search
		results, err = h.hybridSearchService.Search(c.Request.Context(), &req)
		if err != nil && h.searchRepo != nil {
			// Fall back to PostgreSQL FTS, for example while OpenSearch starts
			fmt.Printf("Hybrid search error, falling back to PostgreSQL: %v\n", err)
			failoverReason = getFailoverReason(err)
			usedFallback = true
			fallbackStartTime = time.Now()
			metrics.SearchFallbackTotal.WithLabelValues(failoverReason).Inc()

			results, err = h.searchRepo.Search(c.Request.Context(), &req)
			metrics.SearchFallbackDuration.WithLabelValues(failoverReason).Observe(float64(time.Since(fallbackStartTime).Milliseconds()))
		}
		if err != nil {
			fmt.Printf("Hybrid search error: %v\n", err)
			metrics.SearchQueriesTotal.WithLabelValues("hybrid", "unavailable").Inc()

			c.Header("Retry-After", "60") // Suggest retry after 60 seconds
			c.JSON(http.StatusServiceUnavailable, gin.H{
				"error": "Search service is temporarily unavailable. Please try again in about 1 minute.",
			})
			return
		}
	} else if h.useOpenSearch && h.openSearchService != nil {
		// Use OpenSearch BM25 only
		results, err = h.openSearchService.Search(c.Request.Context(), &req)
		if err != nil {
			// Fall back to PostgreSQL FTS
			fmt.Printf("OpenSearch error, falling back to PostgreSQL: %v\n", err)
			failoverReason = getFailoverReason(err)
			usedFallback = true
			fallbackStartTime = time.Now()

			// Track failover event
			metrics.SearchFallbackTotal.WithLabelValues(failoverReason).Inc()

			results, err = h.searchRepo.Search(c.Request.Context(), &req)
			if err != nil {
				// PostgreSQL fallback also failed
				fmt.Printf("PostgreSQL fallback error: %v\n", err)
				c.JSON(http.StatusInternalServerError, gin.H{
					"error": "Failed to perform search",
				})
				return
			}

			// Track fallback latency
			fallbackDuration := time.Since(fallbackStartTime).Milliseconds()
			metrics.SearchFallbackDuration.WithLabelValues(failoverReason).Observe(float64(fallbackDuration))
		}
	} else {
		// Fall back to PostgreSQL FTS
		results, err = h.searchRepo.Search(c.Request.Context(), &req)
		if err != nil {
			fmt.Printf("Search error: %v\n", err)
			c.JSON(http.StatusInternalServerError, gin.H{
				"error": "Failed to perform search",
			})
			return
		}
	}
	if results == nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"error": "Search provider returned no response",
		})
		return
	}

	// Add failover headers if fallback was used
	if usedFallback {
		c.Header("X-Search-Failover", "true")
		c.Header("X-Search-Failover-Reason", failoverReason)
		c.Header("X-Search-Failover-Service", "opensearch")
	}

	// Enforce the public response contract at the HTTP boundary as a final
	// compatibility guard for injected or rolling-deployment search providers.
	results.SyncTwitchCategoryAliases()
	hidePrivateUserFields(results)
	if h.AddReactions != nil {
		viewer, _ := c.Get("user")
		if user, ok := viewer.(*models.User); ok {
			h.AddReactions(c.Request.Context(), results.Results.Clips, &user.ID)
		}
	}

	// Track search analytics (optional, get user ID if authenticated)
	totalResults := results.Counts.Clips + results.Counts.Creators + results.Counts.Games + results.Counts.Tags

	// Try to get user from context (if authenticated)
	if h.searchRepo != nil && req.Query != "" { // a said-only search has no query to record
		if userVal, exists := c.Get("user"); exists {
			if user, ok := userVal.(*models.User); ok {
				// Track search with user ID
				_ = h.searchRepo.TrackSearch(c.Request.Context(), &user.ID, req.Query, totalResults)
			}
		} else {
			// Track anonymous search
			_ = h.searchRepo.TrackSearch(c.Request.Context(), nil, req.Query, totalResults)
		}
	}

	c.JSON(http.StatusOK, results)
}

// hidePrivateUserFields removes account details that search must not publish,
// whichever provider returned the users.
func hidePrivateUserFields(results *models.SearchResponse) {
	for i := range results.Results.Creators {
		results.Results.Creators[i].Email = nil
		results.Results.Creators[i].LastLoginAt = nil
	}
}

// getFailoverReason determines the reason for search failover based on the error
func getFailoverReason(err error) string {
	if err == nil {
		return "unknown"
	}

	errStr := err.Error()

	// Check for timeout errors
	if errors.Is(err, context.DeadlineExceeded) || strings.Contains(errStr, "timeout") || strings.Contains(errStr, "deadline exceeded") {
		return "timeout"
	}

	// Check for 5xx errors
	if strings.Contains(errStr, "503") || strings.Contains(errStr, "500") || strings.Contains(errStr, "502") || strings.Contains(errStr, "504") {
		return "error"
	}

	// Check for connection errors
	if strings.Contains(errStr, "connection refused") || strings.Contains(errStr, "connection reset") || strings.Contains(errStr, "no such host") {
		return "error"
	}

	// Default to error for any other failures
	return "error"
}

// validateAndSetDefaults validates search request parameters and sets defaults
func (h *Handler) validateAndSetDefaults(req *models.SearchRequest) error {
	if req.Said != nil {
		said := strings.TrimSpace(*req.Said)
		if utf8.RuneCountInString(said) > 200 {
			return fmt.Errorf("Query parameter 'said' must be at most 200 characters")
		}
		if said == "" {
			req.Said = nil
		} else {
			req.Said = &said
		}
	}
	if req.Query == "" && req.Said == nil {
		return fmt.Errorf("Query parameter 'q' or 'said' is required")
	}
	if req.Query == "" {
		// A transcript phrase alone searches clips only.
		req.Type = "clips"
	}

	if req.Page < 1 {
		req.Page = 1
	}

	if req.Limit < 1 || req.Limit > 100 {
		req.Limit = 20
	}

	// Set default sort if not specified
	if req.Sort == "" {
		req.Sort = "relevance"
	}

	return nil
}

// GetSuggestions handles autocomplete suggestions
// GET /api/v1/search/suggestions
func (h *Handler) GetSuggestions(c *gin.Context) {
	query := c.Query("q")

	if query == "" || len(query) < 2 {
		c.JSON(http.StatusOK, gin.H{
			"suggestions": []models.SearchSuggestion{},
		})
		return
	}

	limit := 10 // Default limit for suggestions

	var suggestions []models.SearchSuggestion
	var err error
	var usedFallback bool
	var failoverReason string
	var fallbackStartTime time.Time

	// Use OpenSearch or PostgreSQL fallback
	if h.useOpenSearch && h.openSearchService != nil {
		suggestions, err = h.openSearchService.GetSuggestions(c.Request.Context(), query, limit)
		if err != nil {
			// Fall back to PostgreSQL
			fmt.Printf("OpenSearch suggestions error, falling back to PostgreSQL: %v\n", err)
			failoverReason = getFailoverReason(err)
			usedFallback = true
			fallbackStartTime = time.Now()

			// Track failover event
			metrics.SearchFallbackTotal.WithLabelValues(failoverReason).Inc()

			suggestions, err = h.searchRepo.GetSuggestions(c.Request.Context(), query, limit)
			if err != nil {
				c.JSON(http.StatusInternalServerError, gin.H{
					"error": "Failed to get suggestions",
				})
				return
			}

			// Track fallback latency
			fallbackDuration := time.Since(fallbackStartTime).Milliseconds()
			metrics.SearchFallbackDuration.WithLabelValues(failoverReason).Observe(float64(fallbackDuration))
		}
	} else {
		suggestions, err = h.searchRepo.GetSuggestions(c.Request.Context(), query, limit)
		if err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{
				"error": "Failed to get suggestions",
			})
			return
		}
	}

	// Add failover headers if fallback was used
	if usedFallback {
		c.Header("X-Search-Failover", "true")
		c.Header("X-Search-Failover-Reason", failoverReason)
		c.Header("X-Search-Failover-Service", "opensearch")
	}

	c.JSON(http.StatusOK, gin.H{
		"query":       query,
		"suggestions": suggestions,
	})
}

// SearchWithScores handles search requests that include similarity scores
// GET /api/v1/search/scores
func (h *Handler) SearchWithScores(c *gin.Context) {
	var req models.SearchRequest

	// Bind query parameters
	if err := bindSearchQuery(c.Request.URL.Query(), &req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{
			"error": "Invalid query parameters",
		})
		return
	}
	req.SyncTwitchCategoryAliases()

	// Validate and set defaults
	if err := h.validateAndSetDefaults(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{
			"error": err.Error(),
		})
		return
	}

	// Only hybrid search supports scores
	if !h.useHybridSearch || h.hybridSearchService == nil {
		c.JSON(http.StatusBadRequest, gin.H{
			"error": "Hybrid search with similarity scores is not enabled",
		})
		return
	}

	// Perform search with scores
	results, err := h.hybridSearchService.SearchWithScores(c.Request.Context(), &req)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"error": "Failed to perform search",
		})
		return
	}
	results.SearchResponse.SyncTwitchCategoryAliases()
	hidePrivateUserFields(&results.SearchResponse)

	// Track search analytics
	totalResults := results.Counts.Clips + results.Counts.Creators + results.Counts.Games + results.Counts.Tags

	// Try to get user from context (if authenticated); a said-only search
	// has no query to record.
	if userVal, exists := c.Get("user"); exists && req.Query != "" {
		if user, ok := userVal.(*models.User); ok {
			_ = h.searchRepo.TrackSearch(c.Request.Context(), &user.ID, req.Query, totalResults)
		}
	} else if req.Query != "" {
		_ = h.searchRepo.TrackSearch(c.Request.Context(), nil, req.Query, totalResults)
	}

	c.JSON(http.StatusOK, results)
}

// GetTrendingSearches returns the most popular search queries
// GET /api/v1/search/trending
func (h *Handler) GetTrendingSearches(c *gin.Context) {
	days := parseIntQueryParam(c, "days", 7, 1, 365)

	limit := parseIntQueryParam(c, "limit", 20, 1, 100)

	searches, err := h.searchRepo.GetTrendingSearches(c.Request.Context(), days, limit)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"error": "Failed to get trending searches",
		})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"trending_searches": searches,
		"days":              days,
		"limit":             limit,
	})
}

// GetFailedSearches returns searches that returned no results
// GET /api/v1/search/failed
func (h *Handler) GetFailedSearches(c *gin.Context) {
	days := parseIntQueryParam(c, "days", 7, 1, 365)

	limit := parseIntQueryParam(c, "limit", 20, 1, 100)

	searches, err := h.searchRepo.GetFailedSearches(c.Request.Context(), days, limit)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"error": "Failed to get failed searches",
		})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"failed_searches": searches,
		"days":            days,
		"limit":           limit,
	})
}

// GetSearchHistory returns a user's recent search queries
// GET /api/v1/search/history
func (h *Handler) GetSearchHistory(c *gin.Context) {
	// Get user from context (requires authentication)
	userVal, exists := c.Get("user")
	if !exists {
		c.JSON(http.StatusUnauthorized, gin.H{
			"error": "Authentication required",
		})
		return
	}

	user, ok := userVal.(*models.User)
	if !ok {
		c.JSON(http.StatusUnauthorized, gin.H{
			"error": "Invalid user context",
		})
		return
	}

	limit := parseIntQueryParam(c, "limit", 20, 1, 100)

	history, err := h.searchRepo.GetUserSearchHistory(c.Request.Context(), user.ID, limit)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"error": "Failed to get search history",
		})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"search_history": history,
		"limit":          limit,
	})
}

// ClearSearchHistory deletes the user's searches, or those for the query in ?query=.
// DELETE /api/v1/search/history
func (h *Handler) ClearSearchHistory(c *gin.Context) {
	userID, ok := c.MustGet("user_id").(uuid.UUID)
	if !ok {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "Invalid user ID"})
		return
	}
	if err := h.searchRepo.ClearUserSearchHistory(c.Request.Context(), userID, c.Query("query")); err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "Failed to clear search history"})
		return
	}
	c.Status(http.StatusNoContent)
}

// GetSearchAnalytics returns overall search analytics (admin only)
// GET /api/v1/search/analytics
func (h *Handler) GetSearchAnalytics(c *gin.Context) {
	// Check if user is admin (requires authentication and admin role)
	userVal, exists := c.Get("user")
	if !exists {
		c.JSON(http.StatusUnauthorized, gin.H{
			"error": "Authentication required",
		})
		return
	}

	user, ok := userVal.(*models.User)
	if !ok || user.Role != "admin" {
		c.JSON(http.StatusForbidden, gin.H{
			"error": "Admin access required",
		})
		return
	}

	days := parseIntQueryParam(c, "days", 7, 1, 365)

	summary, err := h.searchRepo.GetSearchAnalyticsSummary(c.Request.Context(), days)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"error": "Failed to get search analytics",
		})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"analytics": summary,
		"days":      days,
	})
}
