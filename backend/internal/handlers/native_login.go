package handlers

import (
	"errors"
	"net/http"
	"net/url"

	"git.subcult.tv/subculture-collective/clpr/internal/models"
	"git.subcult.tv/subculture-collective/clpr/internal/services"
	"github.com/gin-gonic/gin"
)

// nativeLogin finishes sign-ins for the iOS and Android apps. Unlike
// loginSession it returns tokens and MFA challenges in the response body and
// sets no cookies.
type nativeLogin struct {
	tokens     sessionTokenIssuer
	mfa        loginMFAGate
	challenges mfaChallengeStore
}

// NativeSession is the response that signs an app in.
type NativeSession struct {
	MFARequired  bool   `json:"mfa_required"`
	AccessToken  string `json:"access_token"`
	RefreshToken string `json:"refresh_token"`
	ExpiresIn    int    `json:"expires_in"`
}

// NativeMFAChallenge is the response when an app must still send an MFA code.
type NativeMFAChallenge struct {
	MFARequired  bool   `json:"mfa_required"`
	MFAChallenge string `json:"mfa_challenge"`
	ExpiresIn    int    `json:"expires_in"`
}

// begin is called once Twitch has identified the user. It writes the response
// unless it returns an error, and any error means no session.
func (n *nativeLogin) begin(c *gin.Context, user *models.User) error {
	if user.IsBanned {
		return services.ErrUserBanned
	}
	if n.mfa == nil || n.challenges == nil {
		return errors.New("native sign-in has no MFA check")
	}
	// Apps have no trusted devices, so no device fingerprint skips the code.
	required, err := n.mfa.LoginRequiresMFA(c.Request.Context(), user.ID, "")
	if err != nil {
		return err
	}
	if !required {
		return n.issue(c, user)
	}
	token, err := n.challenges.Create(c.Request.Context(), user.ID)
	if err != nil {
		return err
	}
	c.Header("Cache-Control", "no-store")
	c.JSON(http.StatusOK, NativeMFAChallenge{
		MFARequired: true, MFAChallenge: token, ExpiresIn: int(services.MFALoginChallengeTTL.Seconds()),
	})
	return nil
}

// issue writes a new session for a user who has passed every step.
func (n *nativeLogin) issue(c *gin.Context, user *models.User) error {
	access, refresh, err := n.tokens.GenerateTokensForUser(c.Request.Context(), user)
	if err != nil {
		return err
	}
	c.Header("Cache-Control", "no-store")
	c.JSON(http.StatusOK, NativeSession{AccessToken: access, RefreshToken: refresh, ExpiresIn: accessTokenSeconds})
	return nil
}

// initiateNative starts a sign-in for an app and sends the browser to Twitch.
func (h *AuthHandler) initiateNative(c *gin.Context, client string) {
	state := c.Query("state")
	authURL, err := h.authService.GenerateNativeAuthURL(c.Request.Context(), client, state,
		c.Query("code_challenge"), c.Query("code_challenge_method"))
	switch {
	case errors.Is(err, services.ErrOAuthUnavailable):
		h.redirectToApp(c, url.Values{"error": {"temporarily_unavailable"}, "state": {state}})
	case err != nil:
		c.JSON(http.StatusBadRequest, gin.H{"error": "Invalid sign-in request"})
	default:
		c.Header("Cache-Control", "no-store")
		c.Redirect(http.StatusTemporaryRedirect, authURL)
	}
}

// returnToApp passes Twitch's answer to the app that started the sign-in. Only
// known error values are passed on.
func (h *AuthHandler) returnToApp(c *gin.Context, code, state string) {
	result := url.Values{"state": {state}}
	if code == "" {
		h.authService.CancelNativeSignIn(c.Request.Context(), state)
		result.Set("error", "sign_in_failed")
		if c.Query("error") == "access_denied" {
			result.Set("error", "access_denied")
		}
	} else if err := h.authService.BindNativeCode(c.Request.Context(), code, state); errors.Is(err, services.ErrOAuthUnavailable) {
		result.Set("error", "temporarily_unavailable")
	} else if err != nil {
		result.Set("error", "sign_in_failed")
	} else {
		result.Set("code", code)
	}
	h.redirectToApp(c, result)
}

// redirectToApp uses an address on our own domain. The phone gives it only to
// the app that clpr.tv's association files name.
func (h *AuthHandler) redirectToApp(c *gin.Context, result url.Values) {
	c.Header("Cache-Control", "no-store")
	c.Redirect(http.StatusTemporaryRedirect, h.frontendURL()+"/app/signed-in?"+result.Encode())
}
