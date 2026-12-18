package handlers

import (
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"testing"

	"git.subcult.tv/subculture-collective/clpr/config"
	"git.subcult.tv/subculture-collective/clpr/internal/services"
	redispkg "git.subcult.tv/subculture-collective/clpr/pkg/redis"
	"github.com/gin-gonic/gin"
)

func TestOAuthStateUnavailable(t *testing.T) {
	host, port := os.Getenv("TEST_REDIS_HOST"), os.Getenv("TEST_REDIS_PORT")
	if host == "" {
		host = "localhost"
	}
	if port == "" {
		port = "6380"
	}
	client, err := redispkg.NewClient(&config.RedisConfig{Host: host, Port: port})
	if err != nil {
		t.Skip("requires test Redis")
	}
	cfg := &config.Config{}
	h := NewAuthHandler(services.NewAuthService(cfg, nil, nil, client, nil), cfg, nil, nil)
	r := gin.New()
	r.GET("/login", h.InitiateOAuth)
	r.GET("/callback", h.HandleCallback)
	r.POST("/callback", h.HandlePKCECallback)
	const callback = "/callback?code=code&state=missing-state"
	w := httptest.NewRecorder()
	r.ServeHTTP(w, httptest.NewRequest(http.MethodGet, callback, nil))
	if w.Code != http.StatusBadRequest {
		t.Fatalf("missing state returned %d", w.Code)
	}
	if err := client.Close(); err != nil {
		t.Fatal(err)
	}
	for _, req := range []*http.Request{
		httptest.NewRequest(http.MethodGet, "/login", nil),
		httptest.NewRequest(http.MethodGet, callback, nil),
		httptest.NewRequest(http.MethodPost, "/callback", strings.NewReader(`{"code":"code","state":"state","code_verifier":"verifier"}`)),
	} {
		w := httptest.NewRecorder()
		r.ServeHTTP(w, req)
		if w.Code != http.StatusServiceUnavailable || w.Header().Get("Retry-After") == "" || !strings.Contains(w.Body.String(), "temporarily_unavailable") {
			t.Errorf("%s %s returned %d without a retryable error", req.Method, req.URL.Path, w.Code)
		}
	}
	req := httptest.NewRequest(http.MethodGet, callback, nil)
	req.Header.Set("Accept", "text/html")
	w = httptest.NewRecorder()
	r.ServeHTTP(w, req)
	if w.Code != http.StatusSeeOther || !strings.Contains(w.Header().Get("Location"), "/login?error=Sign") {
		t.Errorf("expected login recovery page, got %d", w.Code)
	}
}
