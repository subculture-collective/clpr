package handlers

import (
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/gin-gonic/gin"

	"git.subcult.tv/subculture-collective/clpr/internal/services"
)

func TestWriteUpstreamUnavailable(t *testing.T) {
	gin.SetMode(gin.TestMode)

	w := httptest.NewRecorder()
	c, _ := gin.CreateTestContext(w)
	err := fmt.Errorf("wrapped: %w", &services.UpstreamUnavailableError{Message: "try later", RetryAfter: 12})
	if !writeUpstreamUnavailable(c, err) {
		t.Fatal("upstream error not handled")
	}
	if w.Code != http.StatusServiceUnavailable {
		t.Fatalf("status = %d, want 503", w.Code)
	}
	if got := w.Header().Get("Retry-After"); got != "12" {
		t.Fatalf("Retry-After = %q, want 12", got)
	}

	w = httptest.NewRecorder()
	c, _ = gin.CreateTestContext(w)
	if writeUpstreamUnavailable(c, errors.New("other")) {
		t.Fatal("unrelated error handled")
	}
	if w.Code != http.StatusOK || w.Header().Get("Retry-After") != "" {
		t.Fatalf("wrote a response for an unrelated error: %d", w.Code)
	}
}
