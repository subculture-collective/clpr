package services

import (
	"context"
	"errors"
	"fmt"
	"testing"

	"git.subcult.tv/subculture-collective/clpr/internal/repository"
	"git.subcult.tv/subculture-collective/clpr/pkg/twitch"
	"github.com/jackc/pgx/v5/pgconn"
)

type timeoutErr struct{}

func (timeoutErr) Error() string   { return "i/o timeout" }
func (timeoutErr) Timeout() bool   { return true }
func (timeoutErr) Temporary() bool { return true }

func TestClassifyTwitchLookupError(t *testing.T) {
	tests := []struct {
		name      string
		err       error
		retryable bool
		retry     int
	}{
		{"rate limit", &twitch.RateLimitError{Message: "x", RetryAfter: 8}, true, 8},
		{"rate limit without hint", &twitch.RateLimitError{Message: "x"}, true, 30},
		{"circuit open", &twitch.CircuitBreakerError{Message: "open"}, true, 30},
		{"auth", &twitch.AuthError{Message: "bad secret"}, true, 30},
		{"wrapped auth", fmt.Errorf("wrap: %w", &twitch.AuthError{Message: "x"}), true, 30},
		{"twitch 502", &twitch.APIError{StatusCode: 502, Message: "x"}, true, 30},
		{"twitch 429 body", &twitch.APIError{StatusCode: 429, Message: "x"}, true, 30},
		{"deadline", fmt.Errorf("request failed after 3 attempts: %w", context.DeadlineExceeded), true, 30},
		{"net timeout", timeoutErr{}, true, 30},
		{"bad request is the caller's", &twitch.APIError{StatusCode: 400, Message: "bad id"}, false, 0},
		{"unknown", errors.New("decode failure"), false, 0},
	}
	for _, tt := range tests {
		got := classifyTwitchLookupError(tt.err)
		if (got != nil) != tt.retryable {
			t.Errorf("%s: retryable = %v, want %v", tt.name, got != nil, tt.retryable)
			continue
		}
		if got != nil && got.RetryAfter != tt.retry {
			t.Errorf("%s: RetryAfter = %d, want %d", tt.name, got.RetryAfter, tt.retry)
		}
	}
}

func TestUniqueViolationDetectionThroughWrapping(t *testing.T) {
	pgErr := &pgconn.PgError{Code: "23505"}
	if !repository.IsUniqueViolation(fmt.Errorf("failed to create clip: %w", pgErr)) {
		t.Fatal("wrapped 23505 not detected")
	}
	if repository.IsUniqueViolation(&pgconn.PgError{Code: "23503"}) || repository.IsUniqueViolation(errors.New("x")) {
		t.Fatal("non-unique error detected as unique")
	}
	if got := alreadyPostedError(); got.Field != "clip_url" || got.Message != "This clip has already been posted by another user" {
		t.Fatalf("alreadyPostedError = %+v", got)
	}
}
