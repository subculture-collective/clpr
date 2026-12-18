//go:build integration

package main

import (
	"context"
	"encoding/json"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"slices"
	"strings"
	"testing"

	"git.subcult.tv/subculture-collective/clpr/config"
	"git.subcult.tv/subculture-collective/clpr/internal/handlers"
	"git.subcult.tv/subculture-collective/clpr/internal/services"
	"git.subcult.tv/subculture-collective/clpr/internal/testutil"
	"git.subcult.tv/subculture-collective/clpr/pkg/utils"
	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
)

func TestMain(m *testing.M) {
	os.Exit(testutil.RunWithDatabase(m, "api"))
}

func TestPublicClipWithoutRedis(t *testing.T) {
	testutil.RequirePackageDatabase(t)
	// A local listener that never answers also covers a stalled Redis connection.
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer listener.Close()
	host, port, err := net.SplitHostPort(listener.Addr().String())
	if err != nil {
		t.Fatal(err)
	}
	cfg := &config.Config{
		Server:   config.ServerConfig{Environment: "development", GinMode: gin.DebugMode},
		Database: *testutil.DatabaseConfig(),
		Redis:    config.RedisConfig{Host: host, Port: port},
	}
	cfg.RateLimit.Abuse.Enabled = true
	infra := initInfrastructure(cfg)
	defer infra.DB.Close()
	defer infra.Redis.Close()
	repos := initRepositories(infra.DB.Pool)
	id := uuid.New()
	_, err = infra.DB.Pool.Exec(context.Background(), `INSERT INTO clips
        (id,twitch_clip_id,twitch_clip_url,embed_url,title,creator_name,broadcaster_name,created_at)
        VALUES($1,$2,'https://clips.twitch.tv/demo','https://clips.twitch.tv/embed','Public demo','creator','channel',now())`, id, id.String())
	if err != nil {
		t.Fatal(err)
	}

	h := zeroHandlers()
	svcs := &Services{Auth: services.NewAuthService(cfg, repos.User, repos.RefreshToken, infra.Redis, infra.JWTManager)}
	clips := services.NewClipService(repos.Clip, repos.DiscoveryClip, repos.Vote, repos.Favorite,
		repos.User, repos.WatchHistory, infra.Redis, repos.AuditLog, nil)
	h.Clip = handlers.NewClipHandler(clips, nil)
	router := newRouter()
	applyGlobalMiddleware(router, cfg, infra, svcs, utils.GetLogger())
	v1 := router.Group("/api/v1")
	registerPublicRoutes(router, v1, h, svcs, infra, cfg)
	registerClipRoutes(v1, h, svcs, infra)
	request := httptest.NewRequest(http.MethodPost, "/api/v1/logs", nil)
	request.AddCookie(&http.Cookie{Name: "access_token", Value: "test"})
	request.AddCookie(&http.Cookie{Name: "csrf_token", Value: "incorrect"})
	request.Header.Set("X-CSRF-Token", "different")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, request)
	if w.Code != http.StatusForbidden {
		t.Fatalf("mismatched CSRF token returned %d", w.Code)
	}

	get := func(path string) *httptest.ResponseRecorder {
		t.Helper()
		w := httptest.NewRecorder()
		router.ServeHTTP(w, httptest.NewRequest(http.MethodGet, path, nil))
		if w.Code != http.StatusOK {
			t.Fatalf("%s returned %d", path, w.Code)
		}
		return w
	}
	var ready struct {
		Degraded []string `json:"degraded_dependencies"`
	}
	if err := json.Unmarshal(get("/health/ready").Body.Bytes(), &ready); err != nil || !slices.Contains(ready.Degraded, "redis") {
		t.Fatalf("expected degraded Redis dependency, got %+v, err %v", ready, err)
	}
	if !strings.Contains(get("/api/v1/clips/"+id.String()).Body.String(), "Public demo") {
		t.Fatal("public clip missing")
	}
}
