//go:build integration

package main

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"sync"
	"testing"
	"time"

	"git.subcult.tv/subculture-collective/clpr/config"
	"git.subcult.tv/subculture-collective/clpr/internal/handlers"
	"git.subcult.tv/subculture-collective/clpr/internal/services"
	"git.subcult.tv/subculture-collective/clpr/internal/testutil"
	"git.subcult.tv/subculture-collective/clpr/pkg/utils"
	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/pquerna/otp/totp"
)

// twitchDouble answers the two provider calls a sign-in makes. The part of
// the code before the first dot names the Twitch account. Every other request goes to the real transport.
type twitchDouble struct{ next http.RoundTripper }

func (d twitchDouble) RoundTrip(r *http.Request) (*http.Response, error) {
	var body string
	switch r.URL.Host {
	case "id.twitch.tv":
		form, _ := io.ReadAll(r.Body)
		values, _ := url.ParseQuery(string(form))
		id, _, _ := strings.Cut(values.Get("code"), ".")
		body = `{"access_token":"` + id + `","token_type":"bearer","expires_in":3600}`
	case "api.twitch.tv":
		id := strings.TrimPrefix(r.Header.Get("Authorization"), "Bearer ")
		body = `{"data":[{"id":"` + id + `","login":"` + id + `","display_name":"Native"}]}`
	default:
		return d.next.RoundTrip(r)
	}
	return &http.Response{StatusCode: http.StatusOK, Header: http.Header{}, Body: io.NopCloser(strings.NewReader(body)), Request: r}, nil
}

type nativeCaller struct {
	t      *testing.T
	router *gin.Engine
	infra  *Infrastructure
	svcs   *Services
}

type signIn struct{ state, verifier string }

func newNativeCaller(t *testing.T) *nativeCaller {
	t.Helper()
	testutil.RequirePackageDatabase(t)
	cfg := &config.Config{
		Server:   config.ServerConfig{Environment: "development", GinMode: gin.DebugMode},
		Database: *testutil.DatabaseConfig(),
		Redis:    config.RedisConfig{Host: testutil.GetEnv("TEST_REDIS_HOST", "localhost"), Port: testutil.GetEnv("TEST_REDIS_PORT", "6380")},
	}
	cfg.CORS.AllowedOrigins = "https://clpr.tv"
	cfg.Security.MFAEncryptionKey = strings.Repeat("k", 32)
	infra := initInfrastructure(cfg)
	t.Cleanup(func() { infra.DB.Close(); _ = infra.Redis.Close() })
	repos := initRepositories(infra.DB.Pool)
	mfa, err := services.NewMFAService(cfg, repos.MFA, repos.User, services.NewEmailService(&services.EmailConfig{}, repos.EmailNotification, nil))
	if err != nil {
		t.Fatal(err)
	}
	svcs := &Services{
		Auth:                services.NewAuthService(cfg, repos.User, repos.RefreshToken, infra.Redis, infra.JWTManager),
		MFA:                 mfa,
		MFAChallenges:       services.NewMFALoginChallengeStore(infra.Redis),
		NativeMFAChallenges: services.NewNativeMFALoginChallengeStore(infra.Redis),
	}
	h := zeroHandlers()
	h.Auth = handlers.NewAuthHandler(svcs.Auth, cfg, svcs.MFA, svcs.MFAChallenges, svcs.NativeMFAChallenges)
	h.MFA = handlers.NewMFAHandler(svcs.MFA, cfg, svcs.Auth, svcs.MFAChallenges, svcs.NativeMFAChallenges)
	router := newRouter()
	applyGlobalMiddleware(router, cfg, infra, svcs, utils.GetLogger())
	registerAuthRoutes(router.Group("/api/v1"), h, svcs, infra)

	real := http.DefaultTransport
	http.DefaultTransport = twitchDouble{next: real}
	t.Cleanup(func() { http.DefaultTransport = real })
	return &nativeCaller{t: t, router: router, infra: infra, svcs: svcs}
}

func (n *nativeCaller) send(method, path string, body any, edit ...func(*http.Request)) *httptest.ResponseRecorder {
	n.t.Helper()
	data, err := json.Marshal(body)
	if err != nil {
		n.t.Fatal(err)
	}
	r := httptest.NewRequest(method, "/api/v1/auth"+path, bytes.NewReader(data))
	r.Header.Set("Content-Type", "application/json")
	for _, f := range edit {
		f(r)
	}
	w := httptest.NewRecorder()
	n.router.ServeHTTP(w, r)
	return w
}

func (n *nativeCaller) want(w *httptest.ResponseRecorder, status int) map[string]any {
	n.t.Helper()
	if w.Code != status {
		n.t.Fatalf("status %d, want %d", w.Code, status) // the body may hold tokens
	}
	var body map[string]any
	_ = json.Unmarshal(w.Body.Bytes(), &body)
	return body
}

// noCookies fails when a response to an app sets or clears a session cookie.
func (n *nativeCaller) noCookies(w *httptest.ResponseRecorder) {
	n.t.Helper()
	for _, c := range w.Result().Cookies() {
		if c.Name != "csrf_token" {
			n.t.Errorf("app response sets cookie %s", c.Name)
		}
	}
}

func newSignIn() signIn {
	return signIn{state: strings.ReplaceAll(uuid.NewString(), "-", ""), verifier: uuid.NewString() + uuid.NewString()}
}

func (s signIn) query(client string) string {
	sum := sha256.Sum256([]byte(s.verifier))
	q := url.Values{"state": {s.state}, "code_challenge": {base64.RawURLEncoding.EncodeToString(sum[:])}, "code_challenge_method": {"S256"}}
	if client != "" {
		q.Set("client", client)
	}
	return "/twitch?" + q.Encode()
}

func (s signIn) exchange(code string) map[string]string {
	return map[string]string{"code": code, "state": s.state, "code_verifier": s.verifier}
}

// start opens the sign-in as a browser would and returns it ready to exchange.
func (n *nativeCaller) start(client string) signIn {
	n.t.Helper()
	s := newSignIn()
	w := n.send(http.MethodGet, s.query(client), nil)
	n.want(w, http.StatusTemporaryRedirect)
	if to := w.Header().Get("Location"); !strings.HasPrefix(to, "https://id.twitch.tv/oauth2/authorize?") || !strings.Contains(to, "state="+s.state) {
		n.t.Fatalf("start redirects to %s", to)
	}
	return s
}

// twitchReturns is the browser coming back from Twitch with a code. It returns
// the address it is sent on to.
func (n *nativeCaller) twitchReturns(s signIn, code string) string {
	n.t.Helper()
	return n.send(http.MethodGet, "/twitch/callback?code="+code+"&state="+s.state, nil).Header().Get("Location")
}

// finish completes a started sign-in as the given Twitch account. Twitch issues
// a new code every time.
func (n *nativeCaller) finish(s signIn, twitchID string) *httptest.ResponseRecorder {
	n.t.Helper()
	code := twitchID + "." + uuid.NewString()
	n.twitchReturns(s, code)
	return n.send(http.MethodPost, "/twitch/callback", s.exchange(code))
}

func (n *nativeCaller) signInAs(code string) map[string]any {
	n.t.Helper()
	w := n.finish(n.start("android"), code)
	body := n.want(w, http.StatusOK)
	n.noCookies(w)
	if w.Header().Get("Cache-Control") != "no-store" {
		n.t.Error("session response may be cached")
	}
	return body
}

func (n *nativeCaller) me(access any) *httptest.ResponseRecorder {
	return n.send(http.MethodGet, "/me", nil, func(r *http.Request) { r.Header.Set("Authorization", "Bearer "+access.(string)) })
}

func (n *nativeCaller) refresh(token any) *httptest.ResponseRecorder {
	return n.send(http.MethodPost, "/refresh", map[string]any{"refresh_token": token})
}

func (n *nativeCaller) exec(sql string, args ...any) {
	n.t.Helper()
	if _, err := n.infra.DB.Pool.Exec(context.Background(), sql, args...); err != nil {
		n.t.Fatal(err)
	}
}

func account() string { return "native-" + uuid.NewString()[:12] }

// resetLimits keeps the per-address rate limits out of a test with many calls.
func (n *nativeCaller) resetLimits() {
	n.t.Helper()
	for _, pattern := range []string{"ratelimit:*", "rate_limit:*", "abuse:*"} {
		if err := n.infra.Redis.DeletePattern(context.Background(), pattern); err != nil {
			n.t.Fatal(err)
		}
	}
}

func TestNativeSignInProtocol(t *testing.T) {
	n := newNativeCaller(t)
	run := func(name string, f func(t *testing.T, n *nativeCaller)) {
		t.Run(name, func(t *testing.T) {
			sub := *n
			sub.t = t
			sub.resetLimits()
			f(t, &sub)
		})
	}

	run("both apps get a session", func(t *testing.T, n *nativeCaller) {
		for _, client := range []string{"ios", "android"} {
			s, code := n.start(client), account()
			w := n.send(http.MethodGet, "/twitch/callback?code="+code+"&state="+s.state, nil)
			n.want(w, http.StatusTemporaryRedirect)
			if to := w.Header().Get("Location"); to != "https://clpr.tv/app/signed-in?code="+code+"&state="+s.state {
				t.Fatalf("callback redirects to %s", to)
			}
			w = n.send(http.MethodPost, "/twitch/callback", s.exchange(code))
			session := n.want(w, http.StatusOK)
			n.noCookies(w)
			if session["mfa_required"] != false || session["expires_in"] != float64(900) {
				t.Fatalf("session = %v", session)
			}
			if me := n.want(n.me(session["access_token"]), http.StatusOK); me["username"] != code {
				t.Fatalf("signed in as %v", me["username"])
			}
		}
	})

	run("bad starts are refused", func(t *testing.T, n *nativeCaller) {
		s := newSignIn()
		used := n.start("ios")
		for name, path := range map[string]string{
			"unknown client":  s.query("windows"),
			"empty client":    s.query("android") + "&client=",
			"plain challenge": strings.Replace(s.query("android"), "S256", "plain", 1),
			"no challenge":    "/twitch?client=android&state=" + s.state,
			"short state":     strings.Replace(s.query("android"), s.state, "short", 1),
			"state in use":    used.query("android"),
		} {
			if name == "empty client" {
				path = strings.Replace(s.query("android"), "client=android", "client=", 1)
			}
			if w := n.send(http.MethodGet, path, nil); w.Code != http.StatusBadRequest {
				t.Errorf("%s: status %d", name, w.Code)
			}
		}
	})

	run("bad exchanges give no session", func(t *testing.T, n *nativeCaller) {
		s := n.start("android")
		wrong := s
		wrong.verifier = newSignIn().verifier
		n.want(n.finish(wrong, account()), http.StatusBadRequest)
		// A failed try ends the sign-in.
		n.want(n.finish(s, account()), http.StatusBadRequest)

		n.want(n.finish(newSignIn(), account()), http.StatusBadRequest)

		expired := n.start("android")
		key := "oauth:native-state:" + expired.state
		if _, ttl, err := n.infra.Redis.GetWithTTL(context.Background(), key); err != nil || ttl <= 0 || ttl > 5*time.Minute {
			t.Fatalf("state lasts %v, %v; want at most five minutes", ttl, err)
		}
		if err := n.infra.Redis.Expire(context.Background(), key, time.Second); err != nil {
			t.Fatal(err)
		}
		time.Sleep(1100 * time.Millisecond)
		n.want(n.finish(expired, account()), http.StatusBadRequest)
	})

	run("a code works only in the sign-in Twitch returned it to", func(t *testing.T, n *nativeCaller) {
		for _, owner := range []string{"android", ""} {
			for _, other := range []string{"ios", ""} {
				code, right, wrong := account(), n.start(owner), n.start(other)
				n.twitchReturns(right, code)
				n.want(n.send(http.MethodPost, "/twitch/callback", wrong.exchange(code)), http.StatusBadRequest)
				// Sending the browser back again must not move the code.
				again := n.start(other)
				if to := n.twitchReturns(again, code); strings.Contains(to, "code=") {
					t.Fatalf("code of another sign-in passed on to %s", strings.Split(to, "?")[0])
				}
				n.want(n.send(http.MethodPost, "/twitch/callback", again.exchange(code)), http.StatusBadRequest)
				n.want(n.send(http.MethodPost, "/twitch/callback", right.exchange(code)), http.StatusOK)
			}
		}
		// Twitch never returned this one.
		n.want(n.send(http.MethodPost, "/twitch/callback", n.start("ios").exchange(account())), http.StatusBadRequest)
	})

	// Someone who sees the return address has the code and the state. Starting
	// that state again with their own verifier must not get them the session.
	run("a seen return address is worth nothing", func(t *testing.T, n *nativeCaller) {
		for _, owner := range []string{"android", ""} {
			for _, client := range []string{"ios", ""} {
				victim, code := n.start(owner), account()
				n.twitchReturns(victim, code)
				thief := signIn{state: victim.state, verifier: newSignIn().verifier}
				n.send(http.MethodGet, thief.query(client), nil)
				n.twitchReturns(thief, code)
				for range 3 {
					if w := n.send(http.MethodPost, "/twitch/callback", thief.exchange(code)); w.Code != http.StatusBadRequest {
						t.Fatalf("owner %q, restarted as %q: status %d", owner, client, w.Code)
					}
				}
			}
		}
		// A state stays with its first sign-in while that one waits, after a
		// stranger has used it up, and after it has expired.
		for _, owner := range []string{"android", ""} {
			for _, client := range []string{"ios", ""} {
				for _, ended := range []string{"waiting", "used up", "expired"} {
					n.resetLimits()
					victim, code := n.start(owner), account()
					thief := signIn{state: victim.state, verifier: newSignIn().verifier}
					switch ended {
					case "used up":
						n.want(n.send(http.MethodPost, "/twitch/callback", thief.exchange("junk")), http.StatusBadRequest)
					case "expired":
						for _, key := range []string{"oauth:state:", "oauth:native-state:"} {
							if err := n.infra.Redis.Delete(context.Background(), key+victim.state); err != nil {
								t.Fatal(err)
							}
						}
					}
					n.want(n.send(http.MethodGet, thief.query(client), nil), http.StatusBadRequest)
					n.twitchReturns(victim, code)
					n.want(n.send(http.MethodPost, "/twitch/callback", thief.exchange(code)), http.StatusBadRequest)
				}
			}
		}
		n.resetLimits()
		waiting := n.start("")
		n.want(n.send(http.MethodGet, signIn{state: waiting.state, verifier: newSignIn().verifier}.query("ios"), nil), http.StatusBadRequest)
		n.want(n.finish(waiting, account()), http.StatusOK)
		// A code that came back too late belongs to nobody.
		late, code := n.start("ios"), account()
		if err := n.infra.Redis.Delete(context.Background(), "oauth:native-state:"+late.state); err != nil {
			t.Fatal(err)
		}
		n.twitchReturns(late, code)
		for _, client := range []string{"ios", ""} {
			thief := n.start(client)
			n.twitchReturns(thief, code)
			n.want(n.send(http.MethodPost, "/twitch/callback", thief.exchange(code)), http.StatusBadRequest)
		}
	})

	run("the website can reload its sign-in but not change it", func(t *testing.T, n *nativeCaller) {
		s := n.start("")
		n.want(n.send(http.MethodGet, s.query(""), nil), http.StatusTemporaryRedirect)
		changed := signIn{state: s.state, verifier: newSignIn().verifier}
		n.want(n.send(http.MethodGet, changed.query(""), nil), http.StatusBadRequest)
		n.want(n.finish(s, account()), http.StatusOK)
	})

	run("a late answer still returns to the app", func(t *testing.T, n *nativeCaller) {
		s := n.start("ios")
		if err := n.infra.Redis.Delete(context.Background(), "oauth:native-state:"+s.state); err != nil {
			t.Fatal(err)
		}
		if to := n.twitchReturns(s, account()); to != "https://clpr.tv/app/signed-in?error=sign_in_failed&state="+s.state {
			t.Fatalf("redirects to %s", strings.Split(to, "?")[0])
		}
		if w := n.send(http.MethodGet, s.query("ios"), nil); w.Code != http.StatusBadRequest {
			t.Fatalf("used state started again: %d", w.Code)
		}
	})

	run("refreshes at once all succeed", func(t *testing.T, n *nativeCaller) {
		token := n.signInAs(account())["refresh_token"]
		for round := 0; round < 10; round++ {
			var wg sync.WaitGroup
			results := make([]*httptest.ResponseRecorder, 3)
			for i := range results {
				wg.Add(1)
				go func() {
					defer wg.Done()
					time.Sleep(time.Duration(i) * time.Millisecond)
					results[i] = n.refresh(token)
				}()
			}
			wg.Wait()
			for _, w := range results {
				token = n.want(w, http.StatusOK)["refresh_token"]
			}
		}
	})

	run("one code sent many times at once", func(t *testing.T, n *nativeCaller) {
		s, code := n.start("android"), account()
		n.twitchReturns(s, code)
		var wg sync.WaitGroup
		statuses := make([]int, 8)
		for i := range statuses {
			wg.Add(1)
			go func() {
				defer wg.Done()
				statuses[i] = n.send(http.MethodPost, "/twitch/callback", s.exchange(code)).Code
			}()
		}
		wg.Wait()
		sessions := 0
		for _, status := range statuses {
			if status == http.StatusOK {
				sessions++
			}
		}
		if sessions != 1 {
			t.Fatalf("statuses %v, want one session", statuses)
		}
	})

	run("cancelled on Twitch", func(t *testing.T, n *nativeCaller) {
		for sent, passed := range map[string]string{"access_denied": "access_denied", "<b>odd</b>": "sign_in_failed"} {
			s := n.start("ios")
			w := n.send(http.MethodGet, "/twitch/callback?error="+url.QueryEscape(sent)+"&error_description=x&state="+s.state, nil)
			n.want(w, http.StatusTemporaryRedirect)
			if to := w.Header().Get("Location"); to != "https://clpr.tv/app/signed-in?error="+passed+"&state="+s.state {
				t.Fatalf("redirects to %s", to)
			}
			n.want(n.finish(s, account()), http.StatusBadRequest)
		}
	})

	run("refresh rotates and logout revokes", func(t *testing.T, n *nativeCaller) {
		first := n.signInAs(account())
		w := n.refresh(first["refresh_token"])
		second := n.want(w, http.StatusOK)
		n.noCookies(w)
		// A lost response can be retried for ten seconds, then not.
		n.want(n.refresh(first["refresh_token"]), http.StatusOK)
		n.exec(`UPDATE refresh_tokens SET revoked_at = NOW() - interval '11 seconds' WHERE is_revoked`)
		n.want(n.refresh(first["refresh_token"]), http.StatusUnauthorized)

		w = n.send(http.MethodPost, "/logout", map[string]any{"refresh_token": second["refresh_token"]})
		n.want(w, http.StatusOK)
		n.noCookies(w)
		n.want(n.refresh(second["refresh_token"]), http.StatusUnauthorized)
		n.want(n.refresh("not-a-token"), http.StatusUnauthorized)
	})

	run("sign out everywhere", func(t *testing.T, n *nativeCaller) {
		code := account()
		phone, tablet := n.signInAs(code), n.signInAs(code)
		other := n.signInAs(account())
		n.want(n.send(http.MethodPost, "/logout-all", nil), http.StatusUnauthorized)
		rotated := n.want(n.refresh(phone["refresh_token"]), http.StatusOK)
		n.want(n.send(http.MethodPost, "/logout-all", nil, func(r *http.Request) {
			r.Header.Set("Authorization", "Bearer "+tablet["access_token"].(string))
		}), http.StatusOK)
		again := n.signInAs(code)
		for name, token := range map[string]any{"rotated away": phone["refresh_token"], "rotated": rotated["refresh_token"], "tablet": tablet["refresh_token"]} {
			if w := n.refresh(token); w.Code != http.StatusUnauthorized {
				t.Errorf("%s token still works after signing in again: %d", name, w.Code)
			}
		}
		n.want(n.refresh(again["refresh_token"]), http.StatusOK)
		n.want(n.refresh(other["refresh_token"]), http.StatusOK)
	})

	run("banned account", func(t *testing.T, n *nativeCaller) {
		code := account()
		session := n.signInAs(code)
		n.exec(`UPDATE users SET is_banned = true WHERE twitch_id = $1`, code)
		n.want(n.me(session["access_token"]), http.StatusUnauthorized)
		n.want(n.refresh(session["refresh_token"]), http.StatusUnauthorized)
		n.want(n.finish(n.start("ios"), code), http.StatusForbidden)
	})

	run("MFA", func(t *testing.T, n *nativeCaller) {
		ctx, code := context.Background(), account()
		n.signInAs(code)
		var userID uuid.UUID
		if err := n.infra.DB.Pool.QueryRow(ctx, `SELECT id FROM users WHERE twitch_id = $1`, code).Scan(&userID); err != nil {
			t.Fatal(err)
		}
		enrolled, err := n.svcs.MFA.StartEnrollment(ctx, userID, code)
		if err != nil {
			t.Fatal(err)
		}
		totpCode := func() string {
			value, err := totp.GenerateCode(enrolled.Secret, time.Now())
			if err != nil {
				t.Fatal(err)
			}
			return value
		}
		if err := n.svcs.MFA.VerifyEnrollment(ctx, userID, totpCode()); err != nil {
			t.Fatal(err)
		}
		challenge := func() any {
			body := n.signInAs(code)
			if body["mfa_required"] != true || body["access_token"] != nil || body["refresh_token"] != nil || body["expires_in"] != float64(300) {
				t.Fatalf("before the code: %v", body)
			}
			return body["mfa_challenge"]
		}
		verify := func(token any, value string) *httptest.ResponseRecorder {
			return n.send(http.MethodPost, "/mfa/verify-login", map[string]any{"code": value, "mfa_challenge": token, "trust_device": true})
		}

		first := challenge()
		n.want(verify(first, "abc"), http.StatusBadRequest)
		w := verify(first, totpCode())
		session := n.want(w, http.StatusOK)
		n.noCookies(w)
		n.want(n.me(session["access_token"]), http.StatusOK)
		n.want(verify(first, totpCode()), http.StatusUnauthorized)

		n.want(verify(challenge(), enrolled.BackupCodes[0]), http.StatusOK)
		challenge() // trust_device was ignored: the code is still required

		// Each side's challenge works only in its own place.
		web := n.start("")
		w = n.finish(web, code)
		if body := n.want(w, http.StatusOK); body["mfa_required"] != true || body["mfa_challenge"] != nil {
			t.Fatalf("website challenge in the body: %v", body)
		}
		var webChallenge string
		for _, c := range w.Result().Cookies() {
			if c.Name == "mfa_challenge" {
				webChallenge = c.Value
			}
		}
		n.want(verify(webChallenge, totpCode()), http.StatusUnauthorized)
		appChallenge := challenge().(string)
		n.want(n.send(http.MethodPost, "/mfa/verify-login", map[string]any{"code": totpCode()}, func(r *http.Request) {
			r.AddCookie(&http.Cookie{Name: "mfa_challenge", Value: appChallenge})
		}), http.StatusUnauthorized)

		// Clears the account's own lock, so only the challenge's limit counts.
		unlock := func() {
			n.exec(`DELETE FROM mfa_audit_logs WHERE user_id = $1`, userID)
			n.resetLimits()
		}
		unlock()
		last := challenge()
		var wg sync.WaitGroup
		results := make([]*httptest.ResponseRecorder, 9)
		for i := range results {
			wg.Add(1)
			go func() {
				defer wg.Done()
				results[i] = verify(last, "000000")
			}()
		}
		wg.Wait()
		checked := 0
		for _, w := range results {
			if w.Code == http.StatusBadRequest {
				checked++
			}
		}
		if checked >= services.MFALoginChallengeMaxAttempts {
			t.Fatalf("%d wrong codes allowed another try", checked)
		}
		unlock()
		if body := n.want(verify(last, totpCode()), http.StatusUnauthorized); body["code"] != "MFA_CHALLENGE_EXPIRED" {
			t.Fatalf("right code after the limit: %v", body["code"])
		}

		banned := challenge()
		n.exec(`UPDATE users SET is_banned = true WHERE id = $1`, userID)
		n.want(verify(banned, totpCode()), http.StatusForbidden)
	})

	run("the website keeps its cookies and CSRF check", func(t *testing.T, n *nativeCaller) {
		s, code := n.start(""), account()
		w := n.send(http.MethodGet, "/twitch/callback?code="+code+"&state="+s.state, nil)
		if to := w.Header().Get("Location"); !strings.HasPrefix(to, "https://clpr.tv/auth/success?code=") {
			t.Fatalf("website callback redirects to %s", to)
		}
		w = n.send(http.MethodPost, "/twitch/callback", s.exchange(code))
		body := n.want(w, http.StatusOK)
		if body["access_token"] != nil || body["refresh_token"] != nil {
			t.Fatal("website sign-in returned tokens")
		}
		cookies := w.Result().Cookies()
		names := map[string]string{}
		for _, c := range cookies {
			names[c.Name] = c.Value
		}
		if names["access_token"] == "" || names["refresh_token"] == "" {
			t.Fatalf("website cookies missing: %v", len(cookies))
		}
		withCookies := func(r *http.Request) {
			for _, c := range cookies {
				r.AddCookie(c)
			}
		}
		n.want(n.send(http.MethodPost, "/logout-all", nil, withCookies), http.StatusForbidden)
		n.want(n.send(http.MethodPost, "/refresh", nil, withCookies), http.StatusForbidden)
		w = n.send(http.MethodPost, "/refresh", nil, func(r *http.Request) {
			r.AddCookie(&http.Cookie{Name: "refresh_token", Value: names["refresh_token"]})
		})
		n.want(w, http.StatusOK)
		refreshed := false
		for _, c := range w.Result().Cookies() {
			refreshed = refreshed || c.Name == "access_token" && c.Value != ""
		}
		if !refreshed {
			t.Fatal("website refresh set no cookie")
		}
	})
}
