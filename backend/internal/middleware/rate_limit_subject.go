package middleware

import (
	"fmt"
	"strings"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
)

// rateLimitAccountKey holds the account ID that AbuseDetectionMiddleware read
// from a signed session token. It identifies a request for rate limiting only;
// it does not authenticate it, so handlers must not use it.
const rateLimitAccountKey = "rate_limit_account"

const accountSubjectPrefix = "user:"

// TokenIdentifier returns the account a validly signed, unexpired session
// token belongs to, without a database lookup.
type TokenIdentifier interface {
	IdentifyToken(token string) (uuid.UUID, bool)
}

// identifyAccount returns the account ID for the request's access token. The
// refresh token is the fallback, because the access cookie expires after 15
// minutes and the request that renews it must still count as signed in.
func identifyAccount(c *gin.Context, tokens TokenIdentifier) (string, bool) {
	if tokens == nil {
		return "", false
	}
	refreshToken, _ := c.Cookie("refresh_token")
	for _, token := range []string{extractToken(c), refreshToken} {
		if token == "" {
			continue
		}
		if id, ok := tokens.IdentifyToken(token); ok {
			return id.String(), true
		}
	}
	return "", false
}

// rateLimitSubject is who a route limit counts: the account when signed in,
// otherwise the IP address. Sign-in routes count the account only after auth
// middleware has accepted it, so a spare session cannot buy extra attempts.
func rateLimitSubject(c *gin.Context) string {
	if userID, ok := c.Get("user_id"); ok {
		return fmt.Sprintf("%s%v", accountSubjectPrefix, userID)
	}
	if account := c.GetString(rateLimitAccountKey); account != "" && !strings.HasPrefix(c.Request.URL.Path, "/api/v1/auth/") {
		return accountSubjectPrefix + account
	}
	return c.ClientIP()
}
