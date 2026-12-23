package handlers

import (
	"context"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"git.subcult.tv/subculture-collective/clpr/internal/middleware"
	"git.subcult.tv/subculture-collective/clpr/internal/services"
	"github.com/gin-gonic/gin"
)

// slowClipSync takes a while and reports whether its context survived.
type slowClipSync struct {
	clipSyncServiceStub
	started chan struct{}
	ended   chan error
}

func (s *slowClipSync) SyncTrendingClips(ctx context.Context, _ int, _ *services.TrendingSyncOptions) (*services.SyncStats, error) {
	close(s.started)
	time.Sleep(300 * time.Millisecond)
	s.ended <- ctx.Err()
	return &services.SyncStats{ClipsFetched: 1}, ctx.Err()
}

func slowSyncServer(t *testing.T, writeTimeout time.Duration) (*httptest.Server, *slowClipSync) {
	t.Helper()
	gin.SetMode(gin.TestMode)
	sync := &slowClipSync{started: make(chan struct{}), ended: make(chan error, 1)}
	router := gin.New()
	router.Use(middleware.ErrorCorrelationMiddleware())
	router.POST("/sync", NewClipSyncHandler(sync).TriggerSync)
	server := httptest.NewUnstartedServer(router)
	server.Config.WriteTimeout = writeTimeout
	server.Start()
	t.Cleanup(server.Close)
	return server, sync
}

func TestManualSyncOutlivesTheServersWriteTimeout(t *testing.T) {
	server, _ := slowSyncServer(t, 50*time.Millisecond)
	response, err := http.Post(server.URL+"/sync", "application/json", nil)
	if err != nil {
		t.Fatalf("the sync's answer was cut off: %v", err)
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK {
		t.Fatalf("status %d", response.StatusCode)
	}
}

func TestManualSyncFinishesAfterTheClientLeaves(t *testing.T) {
	server, sync := slowSyncServer(t, time.Minute)
	ctx, leave := context.WithCancel(context.Background())
	request, err := http.NewRequestWithContext(ctx, http.MethodPost, server.URL+"/sync", nil)
	if err != nil {
		t.Fatal(err)
	}
	go func() {
		<-sync.started
		leave()
	}()
	if response, err := http.DefaultClient.Do(request); err == nil {
		response.Body.Close()
		t.Fatal("the client should have left")
	}
	if err := <-sync.ended; err != nil {
		t.Fatalf("the sync stopped with its client: %v", err)
	}
}
