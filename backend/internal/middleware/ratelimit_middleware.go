package middleware

import (
	"errors"
	"fmt"
	"log"
	"net/http"
	"strconv"
	"strings"
	"sync"
	"time"

	"git.subcult.tv/subculture-collective/clpr/internal/models"
	redispkg "git.subcult.tv/subculture-collective/clpr/pkg/redis"
	"github.com/gin-gonic/gin"
	goredis "github.com/redis/go-redis/v9"
)

var (
	// IP whitelist for rate limiting bypass (for testing/trusted IPs)
	// Always includes localhost (127.0.0.1, ::1)
	// Additional IPs can be configured via RATE_LIMIT_WHITELIST_IPS environment variable
	rateLimitWhitelist   map[string]bool
	rateLimitWhitelistMu sync.RWMutex
)

// InitRateLimitWhitelist initializes the rate limit whitelist from configuration
// This should be called once at application startup
func InitRateLimitWhitelist(whitelistIPs string) {
	rateLimitWhitelistMu.Lock()
	defer rateLimitWhitelistMu.Unlock()

	// Always keep localhost
	rateLimitWhitelist = map[string]bool{
		"127.0.0.1": true,
		"::1":       true,
	}

	// Add configured IPs
	if whitelistIPs != "" {
		for _, ip := range strings.Split(whitelistIPs, ",") {
			trimmed := strings.TrimSpace(ip)
			if trimmed != "" {
				rateLimitWhitelist[trimmed] = true
			}
		}
	}
}

// isIPWhitelisted checks if an IP is in the whitelist (thread-safe)
func isIPWhitelisted(ip string) bool {
	rateLimitWhitelistMu.RLock()
	defer rateLimitWhitelistMu.RUnlock()
	return rateLimitWhitelist[ip]
}

// All members share the same abuse limits, independent of historical billing.
func getUserRateLimitMultiplier(c *gin.Context) (float64, bool) {
	if _, authenticated := c.Get("user_id"); authenticated {
		if c.GetString("user_role") == models.RoleAdmin {
			return 0, true
		}
	}
	return 1, false
}

// rateLimitEndpoint returns the route template (for example /clips/:id/vote)
// so that limits apply per route rather than per resource. Requests that did
// not match a registered route fall back to the raw path.
func rateLimitEndpoint(c *gin.Context) string {
	if fullPath := c.FullPath(); fullPath != "" {
		return fullPath
	}
	return c.Request.URL.Path
}

// RateLimitMiddleware creates rate limiting middleware using sliding window algorithm.
// It counts signed-in requests per account and anonymous requests per IP.
func RateLimitMiddleware(redis *redispkg.Client, requests int, window time.Duration) gin.HandlerFunc {
	handler, _ := newRateLimitMiddleware(redis, requests, window)
	return handler
}

// newRateLimitMiddleware builds the IP rate limiter together with its own
// in-memory fallback, sized to this route's requests/window, which is used
// while Redis is unavailable.
func newRateLimitMiddleware(redis *redispkg.Client, requests int, window time.Duration) (gin.HandlerFunc, *InMemoryRateLimiter) {
	ipFallbackLimiter := NewInMemoryRateLimiter(requests, window)
	return func(c *gin.Context) {
		// Get client IP and endpoint for granular rate limiting
		ip := c.ClientIP()

		// Skip rate limiting for whitelisted IPs (thread-safe check)
		if isIPWhitelisted(ip) {
			c.Header("X-RateLimit-Bypass", "whitelisted")
			c.Next()
			return
		}

		// Check if user is admin (bypass rate limits)
		multiplier, isAdmin := getUserRateLimitMultiplier(c)
		if isAdmin {
			c.Header("X-RateLimit-Bypass", "admin")
			c.Next()
			return
		}

		// Apply the shared member rate limit
		adjustedLimit := int(float64(requests) * multiplier)
		if adjustedLimit == 0 {
			adjustedLimit = requests
		}

		endpoint := rateLimitEndpoint(c)
		key := fmt.Sprintf("ratelimit:%s:%s", endpoint, rateLimitSubject(c))

		ctx := c.Request.Context()

		// Use sliding window algorithm for more accurate rate limiting
		// Key format: ratelimit:{endpoint}:{user:<id> or ip}:{timestamp_bucket}
		now := time.Now()
		currentWindow := now.Unix() / int64(window.Seconds())
		previousWindow := currentWindow - 1

		currentKey := fmt.Sprintf("%s:%d", key, currentWindow)
		previousKey := fmt.Sprintf("%s:%d", key, previousWindow)

		// Get counts from current and previous windows
		pipe := redis.Pipeline()
		currentCmd := pipe.Get(ctx, currentKey)
		previousCmd := pipe.Get(ctx, previousKey)
		if _, err := pipe.Exec(ctx); err != nil && !errors.Is(err, goredis.Nil) {
			// If Redis pipeline fails, use in-memory fallback rate limiter
			log.Printf("Redis pipeline failed for rate limiting, using in-memory fallback: %v", err)
			allowed, remaining := ipFallbackLimiter.Allow(key)

			if !allowed {
				c.Header("X-RateLimit-Limit", fmt.Sprintf("%d", adjustedLimit))
				c.Header("X-RateLimit-Remaining", "0")
				c.Header("X-RateLimit-Fallback", "true")

				c.JSON(http.StatusTooManyRequests, gin.H{
					"error": "Rate limit exceeded. Please try again later.",
				})
				c.Abort()
				return
			}

			// Add rate limit headers for fallback
			c.Header("X-RateLimit-Limit", fmt.Sprintf("%d", adjustedLimit))
			c.Header("X-RateLimit-Remaining", fmt.Sprintf("%d", remaining))
			c.Header("X-RateLimit-Fallback", "true")
			c.Next()
			return
		}

		currentCount := int64(0)
		if val, err := currentCmd.Result(); err == nil {
			if parsed, err := strconv.ParseInt(val, 10, 64); err != nil {
				log.Printf("Warning: failed to parse currentCount from Redis value '%s': err=%v", val, err)
			} else {
				currentCount = parsed
			}
		}

		previousCount := int64(0)
		if val, err := previousCmd.Result(); err == nil {
			if parsed, err := strconv.ParseInt(val, 10, 64); err != nil {
				log.Printf("Warning: failed to parse previousCount from Redis value '%s': err=%v", val, err)
			} else {
				previousCount = parsed
			}
		}

		// Calculate weighted count for sliding window
		elapsed := float64(now.Unix() % int64(window.Seconds()))
		windowSeconds := float64(window.Seconds())
		weight := (windowSeconds - elapsed) / windowSeconds

		weightedCount := int64(float64(previousCount)*weight) + currentCount

		// Check if rate limit exceeded
		if weightedCount >= int64(adjustedLimit) {
			retryAfter := int(windowSeconds - elapsed)
			c.Header("X-RateLimit-Limit", fmt.Sprintf("%d", adjustedLimit))
			c.Header("X-RateLimit-Remaining", "0")
			c.Header("X-RateLimit-Reset", fmt.Sprintf("%d", now.Unix()+int64(retryAfter)))
			c.Header("Retry-After", fmt.Sprintf("%d", retryAfter))

			c.JSON(http.StatusTooManyRequests, gin.H{
				"error":       "Rate limit exceeded. Please try again later.",
				"retry_after": retryAfter,
			})
			c.Abort()
			return
		}

		// Increment current window counter
		count, err := redis.Increment(ctx, currentKey)
		if err != nil {
			// If Redis fails, use in-memory fallback rate limiter
			log.Printf("Redis increment failed for rate limiting, using in-memory fallback: %v", err)
			allowed, remaining := ipFallbackLimiter.Allow(key)

			if !allowed {
				c.Header("X-RateLimit-Limit", fmt.Sprintf("%d", adjustedLimit))
				c.Header("X-RateLimit-Remaining", "0")
				c.Header("X-RateLimit-Fallback", "true")

				c.JSON(http.StatusTooManyRequests, gin.H{
					"error": "Rate limit exceeded. Please try again later.",
				})
				c.Abort()
				return
			}

			// Add rate limit headers for fallback
			c.Header("X-RateLimit-Limit", fmt.Sprintf("%d", adjustedLimit))
			c.Header("X-RateLimit-Remaining", fmt.Sprintf("%d", remaining))
			c.Header("X-RateLimit-Fallback", "true")
			c.Next()
			return
		}

		// Set expiration on first request (2x window to keep previous window)
		if count == 1 {
			_ = redis.Expire(ctx, currentKey, window*2)
		}

		// Add rate limit headers
		remaining := int64(adjustedLimit) - (weightedCount + 1)
		if remaining < 0 {
			remaining = 0
		}
		c.Header("X-RateLimit-Limit", fmt.Sprintf("%d", adjustedLimit))
		c.Header("X-RateLimit-Remaining", fmt.Sprintf("%d", remaining))
		c.Header("X-RateLimit-Reset", fmt.Sprintf("%d", (currentWindow+1)*int64(window.Seconds())))

		c.Next()
	}, ipFallbackLimiter
}

// RateLimitByUserMiddleware creates rate limiting middleware based on authenticated user
func RateLimitByUserMiddleware(redis *redispkg.Client, requests int, window time.Duration) gin.HandlerFunc {
	handler, _ := newRateLimitByUserMiddleware(redis, requests, window)
	return handler
}

// newRateLimitByUserMiddleware builds the per-user limiter with its own
// in-memory fallback. Anonymous requests use an IP limiter created once here,
// so its fallback state persists across requests.
func newRateLimitByUserMiddleware(redis *redispkg.Client, requests int, window time.Duration) (gin.HandlerFunc, *InMemoryRateLimiter) {
	userFallbackLimiter := NewInMemoryRateLimiter(requests, window)
	ipLimiter := RateLimitMiddleware(redis, requests, window)
	return func(c *gin.Context) {
		// Get user ID from context (set by auth middleware)
		userID, exists := c.Get("user_id")
		if !exists {
			// Fall back to IP-based rate limiting
			ipLimiter(c)
			return
		}

		// Check if user is admin (bypass rate limits)
		multiplier, isAdmin := getUserRateLimitMultiplier(c)
		if isAdmin {
			c.Header("X-RateLimit-Bypass", "admin")
			c.Next()
			return
		}

		// Apply the shared member rate limit
		adjustedLimit := int(float64(requests) * multiplier)
		if adjustedLimit == 0 {
			adjustedLimit = requests
		}

		endpoint := rateLimitEndpoint(c)
		key := fmt.Sprintf("ratelimit:%s:user:%v", endpoint, userID)

		ctx := c.Request.Context()

		// Simple counter approach for authenticated users
		count, err := redis.Increment(ctx, key)
		if err != nil {
			// If Redis fails, use in-memory fallback rate limiter
			log.Printf("Redis increment failed for user rate limiting, using in-memory fallback: %v", err)
			allowed, remaining := userFallbackLimiter.Allow(key)

			if !allowed {
				c.Header("X-RateLimit-Limit", fmt.Sprintf("%d", adjustedLimit))
				c.Header("X-RateLimit-Remaining", "0")
				c.Header("X-RateLimit-Fallback", "true")

				c.JSON(http.StatusTooManyRequests, gin.H{
					"error": "Rate limit exceeded. Please try again later.",
				})
				c.Abort()
				return
			}

			// Add rate limit headers for fallback
			c.Header("X-RateLimit-Limit", fmt.Sprintf("%d", adjustedLimit))
			c.Header("X-RateLimit-Remaining", fmt.Sprintf("%d", remaining))
			c.Header("X-RateLimit-Fallback", "true")
			c.Next()
			return
		}

		// Set expiration on first request
		if count == 1 {
			_ = redis.Expire(ctx, key, window)
		}

		// Check if rate limit exceeded
		if count > int64(adjustedLimit) {
			// Calculate reset time
			now := time.Now()
			resetTime := now.Unix() + int64(window.Seconds())
			retryAfter := int(window.Seconds())

			c.Header("X-RateLimit-Limit", fmt.Sprintf("%d", adjustedLimit))
			c.Header("X-RateLimit-Remaining", "0")
			c.Header("X-RateLimit-Reset", fmt.Sprintf("%d", resetTime))
			c.Header("Retry-After", fmt.Sprintf("%d", retryAfter))

			c.JSON(http.StatusTooManyRequests, gin.H{
				"error":       "Rate limit exceeded. Please try again later.",
				"retry_after": retryAfter,
			})
			c.Abort()
			return
		}

		// Add rate limit headers
		remaining := int64(adjustedLimit) - count
		now := time.Now()
		resetTime := now.Unix() + int64(window.Seconds())
		c.Header("X-RateLimit-Limit", fmt.Sprintf("%d", adjustedLimit))
		c.Header("X-RateLimit-Remaining", fmt.Sprintf("%d", remaining))
		c.Header("X-RateLimit-Reset", fmt.Sprintf("%d", resetTime))

		c.Next()
	}, userFallbackLimiter
}
