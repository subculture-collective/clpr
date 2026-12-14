package twitch

import (
	"context"
	"errors"
	"io"
	"net/http"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"
)

type roundTripFunc func(*http.Request) (*http.Response, error)

func (f roundTripFunc) RoundTrip(r *http.Request) (*http.Response, error) { return f(r) }

func tokenResponse() *http.Response {
	return &http.Response{
		StatusCode: http.StatusOK,
		Header:     http.Header{},
		Body:       io.NopCloser(strings.NewReader(`{"access_token":"tok","expires_in":3600,"token_type":"bearer"}`)),
	}
}

func TestGetTokenSharesOneRefreshAtExpiry(t *testing.T) {
	var calls atomic.Int32
	release := make(chan struct{})
	rt := roundTripFunc(func(*http.Request) (*http.Response, error) {
		calls.Add(1)
		<-release
		return tokenResponse(), nil
	})
	am := NewAuthManager("id", "secret", &http.Client{Transport: rt}, NewMockCache())

	const callers = 20
	var wg sync.WaitGroup
	errs := make([]error, callers)
	tokens := make([]string, callers)
	for i := 0; i < callers; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			tokens[i], errs[i] = am.GetToken(context.Background())
		}()
	}
	time.Sleep(100 * time.Millisecond) // let every caller reach the refresh
	close(release)
	wg.Wait()

	for i := range errs {
		if errs[i] != nil || tokens[i] != "tok" {
			t.Fatalf("caller %d: token %q err %v", i, tokens[i], errs[i])
		}
	}
	if n := calls.Load(); n != 1 {
		t.Fatalf("token requests = %d, want 1", n)
	}
}

func TestRefreshTokenWaiterStopsOnOwnContext(t *testing.T) {
	release := make(chan struct{})
	rt := roundTripFunc(func(*http.Request) (*http.Response, error) {
		<-release
		return tokenResponse(), nil
	})
	am := NewAuthManager("id", "secret", &http.Client{Transport: rt}, NewMockCache())
	defer close(release)

	ctx, cancel := context.WithTimeout(context.Background(), 50*time.Millisecond)
	defer cancel()
	if err := am.RefreshToken(ctx); !errors.Is(err, context.DeadlineExceeded) {
		t.Fatalf("err = %v, want deadline exceeded", err)
	}
}

func TestRateLimitDelay(t *testing.T) {
	now := time.Unix(1_000_000, 0)
	h := func(v string) http.Header {
		hd := http.Header{}
		if v != "" {
			hd.Set("Ratelimit-Reset", v)
		}
		return hd
	}
	tests := []struct {
		name     string
		header   http.Header
		fallback time.Duration
		want     time.Duration
	}{
		{"no header uses fallback", h(""), 2 * time.Second, 2 * time.Second},
		{"header wins", h("1000003"), 1 * time.Second, 3 * time.Second},
		{"past reset waits nothing", h("999990"), 4 * time.Second, 0},
		{"capped", h("1000100"), time.Second, maxRateLimitWait},
		{"garbage uses fallback", h("soon"), 2 * time.Second, 2 * time.Second},
		{"fallback capped", h(""), time.Minute, maxRateLimitWait},
	}
	for _, tt := range tests {
		if got := rateLimitDelay(tt.header, tt.fallback, now); got != tt.want {
			t.Errorf("%s: got %v, want %v", tt.name, got, tt.want)
		}
	}
}

func TestRateLimitRetryStopsOnContextCancel(t *testing.T) {
	var calls atomic.Int32
	rt := roundTripFunc(func(*http.Request) (*http.Response, error) {
		calls.Add(1)
		h := http.Header{}
		h.Set("Ratelimit-Reset", "9999999999") // far future: capped wait
		return &http.Response{StatusCode: http.StatusTooManyRequests, Header: h, Body: io.NopCloser(strings.NewReader(""))}, nil
	})
	c := &Client{
		clientID:       "id",
		httpClient:     &http.Client{Transport: rt},
		authManager:    NewAuthManager("id", "s", &http.Client{Transport: rt}, NewMockCache()),
		rateLimiter:    NewRateLimiter(800),
		circuitBreaker: NewCircuitBreaker(5, time.Second),
	}
	c.authManager.accessToken = "tok"
	c.authManager.tokenExpiry = time.Now().Add(time.Hour)

	ctx, cancel := context.WithTimeout(context.Background(), 100*time.Millisecond)
	defer cancel()
	start := time.Now()
	_, err := c.doRequest(ctx, "GET", "/clips", nil)
	if !errors.Is(err, context.DeadlineExceeded) {
		t.Fatalf("err = %v, want deadline exceeded", err)
	}
	if time.Since(start) > 2*time.Second {
		t.Fatalf("doRequest slept through cancellation: %v", time.Since(start))
	}
	if calls.Load() != 1 {
		t.Fatalf("calls = %d, want 1", calls.Load())
	}
}
