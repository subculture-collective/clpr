package handlers

import (
	"context"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"git.subcult.tv/subculture-collective/clpr/config"
	"git.subcult.tv/subculture-collective/clpr/internal/repository"
	"git.subcult.tv/subculture-collective/clpr/internal/services"
	"github.com/gin-gonic/gin"
	"github.com/jackc/pgx/v5/pgxpool"
	goredis "github.com/redis/go-redis/v9"
)

type unavailableStateStore struct{ err error }

func (s *unavailableStateStore) Get(context.Context, string) (string, error)    { return "", s.err }
func (s *unavailableStateStore) GetDel(context.Context, string) (string, error) { return "", s.err }
func (s *unavailableStateStore) Set(context.Context, string, interface{}, time.Duration) error {
	return s.err
}
func (s *unavailableStateStore) SetNX(context.Context, string, interface{}, time.Duration) (bool, error) {
	if errors.Is(s.err, goredis.Nil) { // empty, not down
		return true, nil
	}
	return false, s.err
}

func TestOAuthStateUnavailable(t *testing.T) {
	client := &unavailableStateStore{err: goredis.Nil}
	cfg := &config.Config{}
	h := NewAuthHandler(services.NewAuthService(cfg, nil, nil, client, nil), cfg, nil, nil, nil)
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
	client.err = errors.New("state store unavailable")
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
	// An app hears about the outage at its own address, not on the login page.
	state := strings.Repeat("s", 43)
	w = httptest.NewRecorder()
	r.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/login?client=android&code_challenge_method=S256&code_challenge="+state+"&state="+state, nil))
	if w.Code != http.StatusTemporaryRedirect || w.Header().Get("Location") != "http://localhost:3000/app/signed-in?error=temporarily_unavailable&state="+state {
		t.Errorf("app outage: %d %s", w.Code, w.Header().Get("Location"))
	}
	req := httptest.NewRequest(http.MethodGet, callback, nil)
	req.Header.Set("Accept", "text/html")
	w = httptest.NewRecorder()
	r.ServeHTTP(w, req)
	if w.Code != http.StatusSeeOther || !strings.Contains(w.Header().Get("Location"), "/login?error=Sign") {
		t.Errorf("expected login recovery page, got %d", w.Code)
	}
}

// A sign-out that could not reach the database must not look finished.
func TestLogoutUnavailable(t *testing.T) {
	pool, err := pgxpool.New(context.Background(), "postgres://u@127.0.0.1:1/none?sslmode=disable&connect_timeout=1")
	if err != nil {
		t.Fatal(err)
	}
	defer pool.Close()
	cfg := &config.Config{}
	h := NewAuthHandler(services.NewAuthService(cfg, nil, repository.NewRefreshTokenRepository(pool), nil, nil), cfg, nil, nil, nil)
	r := gin.New()
	r.POST("/logout", h.Logout)

	req := httptest.NewRequest(http.MethodPost, "/logout", nil)
	req.AddCookie(&http.Cookie{Name: "refresh_token", Value: "token"})
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	if w.Code != http.StatusServiceUnavailable || w.Header().Get("Retry-After") == "" || len(w.Result().Cookies()) == 0 {
		t.Errorf("failed logout: %d, %d cookies cleared", w.Code, len(w.Result().Cookies()))
	}
	w = httptest.NewRecorder()
	r.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/logout", nil))
	if w.Code != http.StatusOK {
		t.Errorf("logout without a session: %d", w.Code)
	}
}
