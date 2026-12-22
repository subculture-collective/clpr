package handlers

import (
	"context"
	"errors"
	"net/http"
	"net/url"
	"strings"
	"time"

	"git.subcult.tv/subculture-collective/clpr/config"
	"git.subcult.tv/subculture-collective/clpr/internal/models"
	"git.subcult.tv/subculture-collective/clpr/internal/repository"
	"git.subcult.tv/subculture-collective/clpr/internal/services"
	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
)

// AuthHandler handles authentication endpoints
type AuthHandler struct {
	authService *services.AuthService
	cfg         *config.Config
	session     *loginSession
	native      *nativeLogin
}

// NewAuthHandler creates a new auth handler. mfaGate and challenges enforce
// the second sign-in step for users with MFA enabled; every sign-in path
// issues its session through them. nativeChallenges holds the same step for the
// iOS and Android apps.
func NewAuthHandler(authService *services.AuthService, cfg *config.Config, mfaGate loginMFAGate, challenges, nativeChallenges mfaChallengeStore) *AuthHandler {
	return &AuthHandler{
		authService: authService,
		cfg:         cfg,
		session:     newLoginSession(cfg, authService, mfaGate, challenges),
		native:      &nativeLogin{tokens: authService, mfa: mfaGate, challenges: nativeChallenges},
	}
}

// frontendURL returns the first allowed CORS origin, used for redirects.
func (h *AuthHandler) frontendURL() string {
	frontendURL := "http://localhost:3000"
	origins := strings.Split(h.cfg.CORS.AllowedOrigins, ",")
	if len(origins) > 0 && strings.TrimSpace(origins[0]) != "" {
		frontendURL = strings.TrimSpace(origins[0])
	}
	return frontendURL
}

func (h *AuthHandler) signInUnavailable(c *gin.Context) {
	const message = "Sign-in is temporarily unavailable. Please try again shortly."
	c.Header("Cache-Control", "no-store")
	if c.Request.Method == http.MethodGet && strings.Contains(c.GetHeader("Accept"), "text/html") {
		c.Redirect(http.StatusSeeOther, h.frontendURL()+"/login?error="+url.QueryEscape(message))
		return
	}
	c.Header("Retry-After", "30")
	c.JSON(http.StatusServiceUnavailable, gin.H{"code": "temporarily_unavailable", "error": message})
}

// InitiateOAuth handles GET /auth/twitch
// Supports PKCE (code_challenge, code_challenge_method parameters)
// The apps add client=ios or client=android.
func (h *AuthHandler) InitiateOAuth(c *gin.Context) {
	if client, ok := c.GetQuery("client"); ok {
		h.initiateNative(c, client)
		return
	}

	// Get PKCE parameters if provided
	codeChallenge := c.Query("code_challenge")
	codeChallengeMethod := c.Query("code_challenge_method")
	clientState := c.Query("state")

	authURL, err := h.authService.GenerateAuthURL(c.Request.Context(), codeChallenge, codeChallengeMethod, clientState)
	if errors.Is(err, services.ErrOAuthUnavailable) {
		h.signInUnavailable(c)
		return
	}
	if errors.Is(err, services.ErrInvalidState) {
		c.JSON(http.StatusBadRequest, gin.H{"error": "Invalid state parameter"})
		return
	}
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"error": "Failed to generate auth URL",
		})
		return
	}

	// Redirect to Twitch authorization page
	c.Redirect(http.StatusTemporaryRedirect, authURL)
}

// HandleCallback handles GET /auth/twitch/callback
// For PKCE flow: returns code and state for frontend to complete
// For non-PKCE flow: directly authenticates and sets cookies
func (h *AuthHandler) HandleCallback(c *gin.Context) {
	code := c.Query("code")
	state := c.Query("state")

	if state != "" {
		native, err := h.authService.IsNativeSignIn(c.Request.Context(), state)
		if err != nil {
			h.signInUnavailable(c)
			return
		}
		if native {
			h.returnToApp(c, code, state)
			return
		}
	}

	if code == "" || state == "" {
		c.JSON(http.StatusBadRequest, gin.H{
			"error": "Missing code or state parameter",
		})
		return
	}

	stateValue, err := h.authService.BindCode(c.Request.Context(), code, state)
	if errors.Is(err, services.ErrOAuthUnavailable) {
		h.signInUnavailable(c)
		return
	}
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{
			"error": "Invalid state parameter",
		})
		return
	}

	// Check if PKCE was used (stateValue contains code challenge)
	if strings.Contains(stateValue, ":") {
		// PKCE flow: return code and state to frontend to complete exchange
		// Frontend will POST to /auth/twitch/callback with code_verifier
		// Redirect to frontend callback route to complete PKCE exchange
		c.Redirect(http.StatusTemporaryRedirect, h.frontendURL()+"/auth/success?code="+url.QueryEscape(code)+"&state="+url.QueryEscape(state))
		return
	}

	// Non-PKCE flow: complete authentication directly
	user, err := h.authService.AuthenticateCallback(c.Request.Context(), code, state, "")
	if errors.Is(err, services.ErrOAuthUnavailable) {
		h.signInUnavailable(c)
		return
	}
	if err != nil {
		if err == services.ErrInvalidState {
			c.JSON(http.StatusBadRequest, gin.H{
				"error": "Invalid state parameter",
			})
			return
		}
		if err == services.ErrUserBanned {
			c.JSON(http.StatusForbidden, gin.H{
				"error": "Your account has been banned",
			})
			return
		}
		// Log the actual error for debugging
		c.Error(err) // This will be logged by Gin's logger middleware
		c.JSON(http.StatusInternalServerError, gin.H{
			"error": "Authentication failed",
		})
		return
	}

	outcome, _, err := h.session.begin(c, user)
	if err != nil {
		h.writeSessionError(c, err)
		return
	}
	if outcome == loginMFARequired {
		c.Redirect(http.StatusTemporaryRedirect, h.frontendURL()+"/auth/success?mfa_required=true")
		return
	}

	// Redirect to frontend with success
	c.Redirect(http.StatusTemporaryRedirect, h.frontendURL()+"/auth/success?success=true")
}

// writeSessionError maps a failure to start a session to a response. MFA
// status lookups that fail must not issue a session.
func (h *AuthHandler) writeSessionError(c *gin.Context, err error) {
	if errors.Is(err, services.ErrUserBanned) {
		c.JSON(http.StatusForbidden, gin.H{"error": "Your account has been banned"})
		return
	}
	c.Error(err)
	c.JSON(http.StatusInternalServerError, gin.H{"error": "Authentication failed"})
}

// HandlePKCECallback handles POST /auth/twitch/callback
// For PKCE flow with code_verifier
func (h *AuthHandler) HandlePKCECallback(c *gin.Context) {
	var body struct {
		Code         string `json:"code" binding:"required"`
		State        string `json:"state" binding:"required"`
		CodeVerifier string `json:"code_verifier" binding:"required"`
	}

	if err := c.ShouldBindJSON(&body); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{
			"error": "Invalid request body",
		})
		return
	}

	// An app's sign-in and a website's never share a state.
	user, err := h.authService.AuthenticateNativeCallback(c.Request.Context(), body.Code, body.State, body.CodeVerifier)
	native := !errors.Is(err, services.ErrNotNativeSignIn)
	if !native {
		user, err = h.authService.AuthenticateCallback(c.Request.Context(), body.Code, body.State, body.CodeVerifier)
	}
	if errors.Is(err, services.ErrOAuthUnavailable) {
		h.signInUnavailable(c)
		return
	}
	if err != nil {
		if err == services.ErrInvalidState {
			c.JSON(http.StatusBadRequest, gin.H{
				"error": "Invalid state parameter",
			})
			return
		}
		if err == services.ErrInvalidCodeVerifier {
			c.JSON(http.StatusBadRequest, gin.H{
				"error": "Invalid code verifier",
			})
			return
		}
		if err == services.ErrUserBanned {
			c.JSON(http.StatusForbidden, gin.H{
				"error": "Your account has been banned",
			})
			return
		}
		c.JSON(http.StatusInternalServerError, gin.H{
			"error": "Authentication failed",
		})
		return
	}
	if native {
		if err := h.native.begin(c, user); err != nil {
			h.writeSessionError(c, err)
		}
		return
	}

	outcome, _, err := h.session.begin(c, user)
	if err != nil {
		h.writeSessionError(c, err)
		return
	}
	if outcome == loginMFARequired {
		c.JSON(http.StatusOK, gin.H{
			"message":      "MFA verification required",
			"mfa_required": true,
		})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"message":      "Authentication successful",
		"mfa_required": false,
	})
}

// TestLogin provides a deterministic login flow for E2E/local environments without Twitch OAuth
func (h *AuthHandler) TestLogin(c *gin.Context) {
	// Guard: disable in production/release modes
	if !h.cfg.AllowsTestLogin() {
		c.JSON(http.StatusForbidden, gin.H{"error": "Test login is disabled in production"})
		return
	}

	var body struct {
		UserID   string `json:"user_id"`
		Username string `json:"username"`
	}

	if err := c.ShouldBindJSON(&body); err != nil || (body.UserID == "" && body.Username == "") {
		c.JSON(http.StatusBadRequest, gin.H{"error": "Provide user_id or username"})
		return
	}

	ctx := c.Request.Context()

	// Resolve user by ID (if provided) otherwise by username
	var userErr error
	var user *models.User
	if body.UserID != "" {
		userID, err := uuid.Parse(body.UserID)
		if err != nil {
			c.JSON(http.StatusBadRequest, gin.H{"error": "Invalid user_id"})
			return
		}
		user, userErr = h.authService.GetUserByID(ctx, userID)
	} else {
		user, userErr = h.authService.GetUserByUsername(ctx, body.Username)
	}

	if userErr != nil {
		if errors.Is(userErr, repository.ErrUserNotFound) {
			c.JSON(http.StatusNotFound, gin.H{"error": "User not found"})
			return
		}
		c.JSON(http.StatusInternalServerError, gin.H{"error": "Failed to lookup user"})
		return
	}

	// Test logins follow the same MFA rule as Twitch sign-ins.
	outcome, tokens, err := h.session.begin(c, user)
	if err != nil {
		if errors.Is(err, services.ErrUserBanned) {
			c.JSON(http.StatusForbidden, gin.H{"error": "User is banned"})
			return
		}
		c.JSON(http.StatusInternalServerError, gin.H{"error": "Failed to generate tokens"})
		return
	}
	if outcome == loginMFARequired {
		c.JSON(http.StatusOK, gin.H{"mfa_required": true})
		return
	}
	accessToken, refreshToken := tokens.access, tokens.refresh

	c.JSON(http.StatusOK, gin.H{
		"user":          user,
		"access_token":  accessToken,
		"refresh_token": refreshToken,
	})
}

// RefreshToken handles POST /auth/refresh
func (h *AuthHandler) RefreshToken(c *gin.Context) {
	// The website sends its cookie; the apps send the token in the body.
	refreshToken, err := c.Cookie("refresh_token")
	fromCookie := err == nil
	if !fromCookie {
		var body struct {
			RefreshToken string `json:"refresh_token"`
		}
		if err := c.ShouldBindJSON(&body); err != nil || body.RefreshToken == "" {
			c.JSON(http.StatusUnauthorized, gin.H{
				"error": "Missing refresh token",
			})
			return
		}
		refreshToken = body.RefreshToken
	}

	// Refresh tokens
	newAccessToken, newRefreshToken, err := h.authService.RefreshAccessToken(c.Request.Context(), refreshToken)
	c.Header("Cache-Control", "no-store")
	if errors.Is(err, services.ErrRefreshRejected) || errors.Is(err, services.ErrUserBanned) {
		c.JSON(http.StatusUnauthorized, gin.H{
			"error": "Failed to refresh token",
		})
		return
	}
	if err != nil {
		// Not the token's fault: a 401 here would sign the user out.
		_ = c.Error(err)
		c.Header("Retry-After", "30")
		c.JSON(http.StatusServiceUnavailable, gin.H{
			"code":  "temporarily_unavailable",
			"error": "Your session could not be refreshed. Please try again shortly.",
		})
		return
	}

	if fromCookie {
		setSessionCookies(c, h.cfg, newAccessToken, newRefreshToken)
	}

	c.JSON(http.StatusOK, gin.H{
		"access_token":  newAccessToken,
		"refresh_token": newRefreshToken,
	})
}

// Logout handles POST /auth/logout
func (h *AuthHandler) Logout(c *gin.Context) {
	// Get refresh token from cookie or body
	refreshToken, err := c.Cookie("refresh_token")
	if err != nil {
		var body struct {
			RefreshToken string `json:"refresh_token"`
		}
		if err := c.ShouldBindJSON(&body); err == nil && body.RefreshToken != "" {
			refreshToken = body.RefreshToken
		}
	}

	// Revoke the refresh token, even if the caller has closed the page.
	var failed error
	if refreshToken != "" {
		ctx, cancel := context.WithTimeout(context.WithoutCancel(c.Request.Context()), 5*time.Second)
		defer cancel()
		failed = h.authService.Logout(ctx, refreshToken)
	}

	h.forgetBrowser(c)
	if failed != nil {
		_ = c.Error(failed)
		c.Header("Retry-After", "30")
		c.JSON(http.StatusServiceUnavailable, gin.H{
			"code":  "temporarily_unavailable",
			"error": "Your session could not be ended. Please try again shortly.",
		})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"message": "Logged out successfully",
	})
}

// LogoutEverywhere handles POST /auth/logout-all
// Ends every session of the signed-in user, in browsers and in the apps.
func (h *AuthHandler) LogoutEverywhere(c *gin.Context) {
	value, _ := c.Get("user")
	user, ok := value.(*models.User)
	if !ok {
		c.JSON(http.StatusUnauthorized, gin.H{"error": "Not authenticated"})
		return
	}
	if err := h.authService.LogoutEverywhere(c.Request.Context(), user); err != nil {
		_ = c.Error(err)
		c.JSON(http.StatusInternalServerError, gin.H{"error": "Failed to sign out everywhere"})
		return
	}
	h.forgetBrowser(c)
	c.JSON(http.StatusOK, gin.H{"message": "Signed out everywhere"})
}

// forgetBrowser clears the session cookies and any pending MFA sign-in. The
// apps keep no cookies, so their responses carry none.
func (h *AuthHandler) forgetBrowser(c *gin.Context) {
	if len(c.Request.Cookies()) == 0 {
		return
	}
	clearSessionCookies(c, h.cfg)
	clearChallengeCookie(c, h.cfg)
}

// GetCurrentUser handles GET /auth/me
func (h *AuthHandler) GetCurrentUser(c *gin.Context) {
	// Get user from context (set by auth middleware)
	userInterface, exists := c.Get("user")
	if !exists {
		c.JSON(http.StatusUnauthorized, gin.H{
			"error": "Not authenticated",
		})
		return
	}

	c.JSON(http.StatusOK, userInterface)
}

// ReauthorizeTwitch handles POST /auth/twitch/reauthorize
// Initiates a new OAuth flow to refresh Twitch profile metadata
func (h *AuthHandler) ReauthorizeTwitch(c *gin.Context) {
	// Get user from context (set by auth middleware) - just verify they're authenticated
	_, exists := c.Get("user")
	if !exists {
		c.JSON(http.StatusUnauthorized, gin.H{
			"error": "Not authenticated",
		})
		return
	}

	// Generate new auth URL (no PKCE for reauthorize)
	authURL, err := h.authService.GenerateAuthURL(c.Request.Context(), "", "", "")
	if errors.Is(err, services.ErrOAuthUnavailable) {
		h.signInUnavailable(c)
		return
	}
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"error": "Failed to generate auth URL",
		})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"auth_url": authURL,
	})
}
