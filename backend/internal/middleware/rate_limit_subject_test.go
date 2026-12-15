package middleware

import (
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"git.subcult.tv/subculture-collective/clpr/config"
	redispkg "git.subcult.tv/subculture-collective/clpr/pkg/redis"
	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
)

type fakeTokens map[string]uuid.UUID

func (f fakeTokens) IdentifyToken(token string) (uuid.UUID, bool) {
	id, ok := f[token]
	return id, ok
}

func newSubjectRouter(redis *redispkg.Client, cfg config.AbuseDetectionConfig, tokens TokenIdentifier) *gin.Engine {
	gin.SetMode(gin.TestMode)
	r := gin.New()
	r.Use(AbuseDetectionMiddleware(redis, cfg, tokens))
	ok := func(c *gin.Context) { c.Status(http.StatusOK) }
	r.GET("/api/v1/subject-read", ok)
	r.GET("/api/v1/subject-limited", RateLimitMiddleware(redis, 2, time.Minute), ok)
	return r
}

func subjectRequest(r http.Handler, path, ip, cookie, token string) *httptest.ResponseRecorder {
	req := httptest.NewRequest(http.MethodGet, path, nil)
	req.RemoteAddr = ip + ":1234"
	if token != "" {
		req.AddCookie(&http.Cookie{Name: cookie, Value: token})
	}
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	return w
}

func TestAbuseDetectionMiddleware_SharedAddressCountsPerAccount(t *testing.T) {
	const ip = "198.51.100.77"
	alice, bob := uuid.New(), uuid.New()
	redis := newAbuseTestRedis(t, ip, accountSubjectPrefix+alice.String(), accountSubjectPrefix+bob.String())
	cfg := testAbuseConfig()
	r := newSubjectRouter(redis, cfg, fakeTokens{"alice": alice, "bob": bob})
	const path = "/api/v1/subject-read"

	for i := 0; i < cfg.ReadPerMinute; i++ {
		if w := subjectRequest(r, path, ip, "access_token", "alice"); w.Code != http.StatusOK {
			t.Fatalf("request %d: got %d", i+1, w.Code)
		}
	}
	if w := subjectRequest(r, path, ip, "access_token", "alice"); w.Code != http.StatusTooManyRequests {
		t.Fatalf("account over the limit: got %d, want 429", w.Code)
	}
	if w := subjectRequest(r, path, "198.51.100.78", "refresh_token", "alice"); w.Code != http.StatusTooManyRequests {
		t.Fatalf("blocked account on another address: got %d, want 429", w.Code)
	}
	if w := subjectRequest(r, path, ip, "access_token", "bob"); w.Code != http.StatusOK {
		t.Fatalf("other account on the same address: got %d, want 200", w.Code)
	}

	// Anonymous traffic, including forged tokens, still counts by address.
	var last int
	for i := 0; i <= cfg.ReadPerMinute; i++ {
		last = subjectRequest(r, path, ip, "access_token", "forged").Code
	}
	if last != http.StatusTooManyRequests {
		t.Fatalf("forged tokens over the limit: got %d, want 429", last)
	}
	// The refresh cookie alone keeps bob signed in on the blocked address.
	if w := subjectRequest(r, path, ip, "refresh_token", "bob"); w.Code != http.StatusOK {
		t.Fatalf("signed-in user on a blocked address: got %d, want 200", w.Code)
	}
}

func TestRecordAbuseOffense_CapsOnlyIPBans(t *testing.T) {
	const ip = "198.51.100.79"
	account := accountSubjectPrefix + uuid.NewString()
	redis := newAbuseTestRedis(t, ip, account)
	cfg := testAbuseConfig()
	cfg.BanDurations = []time.Duration{6 * time.Hour}
	cfg.IPBanMax = time.Hour
	windows := abuseWindowsFor(cfg, abuseClassRead)
	for subject, want := range map[string]time.Duration{ip: time.Hour, account: 6 * time.Hour} {
		got := recordAbuseOffense(t.Context(), redis, cfg, subject, abuseClassRead, windows, time.Now(), windows[0])
		if got != want {
			t.Errorf("%s: ban %v, want %v", subject, got, want)
		}
	}
}

func TestRateLimitMiddleware_SharedAddressCountsPerAccount(t *testing.T) {
	const ip = "198.51.100.80"
	alice, bob := uuid.New(), uuid.New()
	redis := newAbuseTestRedis(t, ip, accountSubjectPrefix+alice.String(), accountSubjectPrefix+bob.String())
	r := newSubjectRouter(redis, DefaultAbuseDetectionConfig(), fakeTokens{"alice": alice, "bob": bob})
	const path = "/api/v1/subject-limited"
	t.Cleanup(func() {
		keys, _ := redis.Keys(t.Context(), "ratelimit:"+path+":*")
		for _, key := range keys {
			_ = redis.Delete(t.Context(), key)
		}
	})

	var last int
	for range 3 {
		last = subjectRequest(r, path, ip, "access_token", "alice").Code
	}
	if last != http.StatusTooManyRequests {
		t.Fatalf("account over the route limit: got %d, want 429", last)
	}
	if w := subjectRequest(r, path, ip, "access_token", "bob"); w.Code != http.StatusOK {
		t.Fatalf("other account on the same address: got %d, want 200", w.Code)
	}
}

func TestRateLimitSubject_SignInRoutesStayPerAddress(t *testing.T) {
	gin.SetMode(gin.TestMode)
	account := uuid.New()
	for path, want := range map[string]string{
		"/api/v1/auth/mfa/verify-login": "198.51.100.81",
		"/api/v1/search":                accountSubjectPrefix + account.String(),
	} {
		c, _ := gin.CreateTestContext(httptest.NewRecorder())
		c.Request = httptest.NewRequest(http.MethodGet, path, nil)
		c.Request.RemoteAddr = "198.51.100.81:1234"
		c.Set(rateLimitAccountKey, account.String())
		if got := rateLimitSubject(c); got != want {
			t.Errorf("%s: got %q, want %q", path, got, want)
		}
		c.Set("user_id", account)
		if got := rateLimitSubject(c); got != accountSubjectPrefix+account.String() {
			t.Errorf("%s authenticated: got %q", path, got)
		}
	}
}
