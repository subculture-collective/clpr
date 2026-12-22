package services

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strings"
	"time"

	"git.subcult.tv/subculture-collective/clpr/config"
	"git.subcult.tv/subculture-collective/clpr/internal/models"
	"git.subcult.tv/subculture-collective/clpr/internal/repository"
	jwtpkg "git.subcult.tv/subculture-collective/clpr/pkg/jwt"
	"github.com/google/uuid"
	goredis "github.com/redis/go-redis/v9"
)

var (
	// ErrOAuthUnavailable indicates that the state store could not complete a request.
	ErrOAuthUnavailable = errors.New("sign-in temporarily unavailable")
	// ErrInvalidState is returned when OAuth state validation fails
	ErrInvalidState = errors.New("invalid state parameter")
	// ErrInvalidCode is returned when OAuth code is invalid
	ErrInvalidCode = errors.New("invalid authorization code")
	// ErrUserBanned is returned when a banned user tries to login
	ErrUserBanned = errors.New("user is banned")
	// ErrRefreshRejected is returned when a refresh token can no longer be used.
	// Any other refresh error is temporary and must not sign the user out.
	ErrRefreshRejected = errors.New("refresh token rejected")
	// ErrInvalidCodeVerifier is returned when PKCE code verifier validation fails
	ErrInvalidCodeVerifier = errors.New("invalid code verifier")

	// base64URLEncoder is a reusable base64 URL encoder without padding
	base64URLEncoder = base64.URLEncoding.WithPadding(base64.NoPadding)
)

// TwitchUser represents a Twitch user from the API
type TwitchUser struct {
	ID              string `json:"id"`
	Login           string `json:"login"`
	DisplayName     string `json:"display_name"`
	Email           string `json:"email"`
	ProfileImageURL string `json:"profile_image_url"`
	Description     string `json:"description"`
}

// TwitchTokenResponse represents the Twitch OAuth token response
type TwitchTokenResponse struct {
	AccessToken  string `json:"access_token"`
	RefreshToken string `json:"refresh_token"`
	ExpiresIn    int    `json:"expires_in"`
	TokenType    string `json:"token_type"`
}

// refreshRotationGrace is how long after rotation the old refresh token still
// works. Tabs that refresh with the same cookie at once would otherwise lose
// the race and be signed out.
const refreshRotationGrace = 10 * time.Second

// authUserStore is the part of the user repository the auth service uses.
type authUserStore interface {
	Create(ctx context.Context, user *models.User) error
	GetByID(ctx context.Context, id uuid.UUID) (*models.User, error)
	GetByTwitchID(ctx context.Context, twitchID string) (*models.User, error)
	GetByUsername(ctx context.Context, username string) (*models.User, error)
	Update(ctx context.Context, user *models.User) error
	UpdateAccountStatus(ctx context.Context, id uuid.UUID, status string) error
	UpdateLastLogin(ctx context.Context, id uuid.UUID) error
}

// authRefreshTokenStore is the part of the refresh token repository the auth service uses.
type authRefreshTokenStore interface {
	Create(ctx context.Context, userID uuid.UUID, tokenHash string, expiresAt time.Time) error
	GetByHash(ctx context.Context, tokenHash string) (uuid.UUID, time.Time, bool, error)
	Revoke(ctx context.Context, tokenHash string) error
	Rotate(ctx context.Context, userID uuid.UUID, previousHash, tokenHash string, expiresAt time.Time, grace time.Duration) (bool, error)
	RevokeAllForUser(ctx context.Context, userID uuid.UUID) error
}

// oauthStateStore keeps the short-lived state used in the Twitch redirect.
type oauthStateStore interface {
	Get(context.Context, string) (string, error)
	GetDel(context.Context, string) (string, error)
	Set(context.Context, string, interface{}, time.Duration) error
	SetNX(context.Context, string, interface{}, time.Duration) (bool, error)
}

// AuthService handles authentication logic
type AuthService struct {
	cfg              *config.Config
	userRepo         authUserStore
	refreshTokenRepo authRefreshTokenStore
	redis            oauthStateStore
	jwtManager       *jwtpkg.Manager
}

// NewAuthService creates a new auth service
func NewAuthService(
	cfg *config.Config,
	userRepo *repository.UserRepository,
	refreshTokenRepo *repository.RefreshTokenRepository,
	redis oauthStateStore,
	jwtManager *jwtpkg.Manager,
) *AuthService {
	return &AuthService{
		cfg:              cfg,
		userRepo:         userRepo,
		refreshTokenRepo: refreshTokenRepo,
		redis:            redis,
		jwtManager:       jwtManager,
	}
}

func oauthState(value string, err error) (string, error) {
	if errors.Is(err, goredis.Nil) || (err == nil && value == "") {
		return "", ErrInvalidState
	}
	if err != nil {
		return "", ErrOAuthUnavailable
	}
	return value, nil
}

// oauthCodeTTL outlasts any code Twitch issues.
const oauthCodeTTL = time.Hour

func oauthCodeKey(code string) string {
	return "oauth:code:" + jwtpkg.HashToken(code)
}

// endedSignIn owns the codes that arrive after their sign-in ended. No sign-in
// matches it.
const endedSignIn = "ended"

func webSignIn(state, stateValue string) string { return "web|" + state + "|" + stateValue }

// BindCode records which website sign-in Twitch returned a code to, and
// returns that sign-in's stored value. Twitch gets no PKCE challenge from us,
// so without this a code could finish any other sign-in. It returns
// ErrInvalidState when the sign-in has ended or the code belongs to another.
func (s *AuthService) BindCode(ctx context.Context, code, state string) (string, error) {
	return s.bindCode(ctx, code, "oauth:state:"+state, func(value string) string { return webSignIn(state, value) })
}

func (s *AuthService) bindCode(ctx context.Context, code, stateKey string, signIn func(string) string) (string, error) {
	value, stateErr := oauthState(s.redis.Get(ctx, stateKey))
	if errors.Is(stateErr, ErrOAuthUnavailable) {
		return "", stateErr
	}
	// The whole sign-in, not just its state: the state travels beside the code,
	// and someone who saw both could start it again with a verifier of theirs.
	claim := endedSignIn
	if stateErr == nil {
		claim = signIn(value)
	}
	stored, err := s.redis.SetNX(ctx, oauthCodeKey(code), claim, oauthCodeTTL)
	if err != nil {
		return "", ErrOAuthUnavailable
	}
	if !stored {
		owner, err := oauthState(s.redis.Get(ctx, oauthCodeKey(code)))
		if err != nil {
			return "", err
		}
		if owner != claim {
			return "", ErrInvalidState
		}
	}
	return value, stateErr
}

// GenerateAuthURL generates the Twitch OAuth authorization URL
// Supports PKCE: if codeChallenge is provided, stores it for later verification
func (s *AuthService) GenerateAuthURL(ctx context.Context, codeChallenge, codeChallengeMethod, clientState string) (string, error) {
	// Validate PKCE parameters: both must be provided, or neither
	if (codeChallenge != "" && codeChallengeMethod == "") || (codeChallenge == "" && codeChallengeMethod != "") {
		return "", errors.New("both codeChallenge and codeChallengeMethod must be provided together for PKCE")
	}

	// Use client-provided state if available, otherwise generate one
	state := clientState
	if state == "" {
		var err error
		state, err = generateRandomState()
		if err != nil {
			return "", fmt.Errorf("failed to generate state: %w", err)
		}
	}

	// Store state in Redis with 5 minute expiration
	stateKey := fmt.Sprintf("oauth:state:%s", state)
	// Without PKCE the value is random, so that starting the state again makes
	// a different sign-in. PKCE values are the ones with a colon.
	stateValue, err := generateRandomState()
	if err != nil {
		return "", fmt.Errorf("failed to generate state: %w", err)
	}

	// If PKCE is used, store code challenge with the state
	if codeChallenge != "" && codeChallengeMethod != "" {
		stateValue = fmt.Sprintf("%s:%s", codeChallenge, codeChallengeMethod)
	}

	unused, err := s.redis.SetNX(ctx, oauthSeenPrefix+state, "web|"+stateValue, oauthSeenTTL)
	if err != nil {
		return "", ErrOAuthUnavailable
	}
	if !unused {
		// Reloading the same request is fine; changing its challenge is not.
		first, err := oauthState(s.redis.Get(ctx, oauthSeenPrefix+state))
		if err != nil {
			return "", err
		}
		if first != "web|"+stateValue {
			return "", ErrInvalidState
		}
	}
	if err := s.redis.Set(ctx, stateKey, stateValue, oauthStateTTL); err != nil {
		return "", ErrOAuthUnavailable
	}

	return s.twitchAuthURL(state), nil
}

// twitchAuthURL builds the Twitch authorization address for a stored state.
func (s *AuthService) twitchAuthURL(state string) string {
	params := url.Values{}
	params.Add("client_id", s.cfg.Twitch.ClientID)
	params.Add("redirect_uri", s.cfg.Twitch.RedirectURI)
	params.Add("response_type", "code")
	params.Add("scope", "user:read:email")
	params.Add("state", state)

	return "https://id.twitch.tv/oauth2/authorize?" + params.Encode()
}

// HandleCallback handles the OAuth callback
// Supports PKCE: if codeVerifier is provided, validates it against stored challenge
func (s *AuthService) HandleCallback(ctx context.Context, code, state, codeVerifier string) (*models.User, string, string, error) {
	user, err := s.AuthenticateCallback(ctx, code, state, codeVerifier)
	if err != nil {
		return nil, "", "", err
	}
	accessToken, refreshToken, err := s.generateTokens(ctx, user)
	if err != nil {
		return nil, "", "", err
	}
	return user, accessToken, refreshToken, nil
}

// AuthenticateCallback completes the Twitch OAuth exchange and returns the
// signed-in user without issuing session tokens, so the caller can require a
// second factor first.
func (s *AuthService) AuthenticateCallback(ctx context.Context, code, state, codeVerifier string) (*models.User, error) {
	// Validate state and get PKCE challenge if exists
	stateKey := fmt.Sprintf("oauth:state:%s", state)
	// Consume the state in one operation. A failed delete must never leave a reusable state.
	stateValue, err := oauthState(s.redis.GetDel(ctx, stateKey))
	if err != nil {
		return nil, err
	}

	// If PKCE was used, validate code verifier
	if strings.Contains(stateValue, ":") {
		parts := strings.SplitN(stateValue, ":", 2)
		if len(parts) == 2 {
			codeChallenge := parts[0]
			codeChallengeMethod := parts[1]

			// Verify code verifier if PKCE is enabled
			if codeVerifier == "" {
				return nil, ErrInvalidCodeVerifier
			}

			if err := verifyPKCE(codeVerifier, codeChallenge, codeChallengeMethod); err != nil {
				return nil, ErrInvalidCodeVerifier
			}
		}
	}

	return s.authenticateWithTwitch(ctx, code, webSignIn(state, stateValue))
}

// authenticateWithTwitch exchanges a code for the sign-in that was just
// consumed and returns the signed-in user.
func (s *AuthService) authenticateWithTwitch(ctx context.Context, code, signIn string) (*models.User, error) {
	// Twitch must have returned this code to this very sign-in.
	owner, err := oauthState(s.redis.Get(ctx, oauthCodeKey(code)))
	if err != nil {
		return nil, err
	}
	if owner != signIn {
		return nil, ErrInvalidState
	}

	// Exchange code for access token
	twitchAccessToken, err := s.exchangeCodeForToken(code)
	if err != nil {
		return nil, fmt.Errorf("failed to exchange code: %w", err)
	}

	// Fetch user profile from Twitch
	twitchUser, err := s.fetchTwitchUser(twitchAccessToken)
	if err != nil {
		return nil, fmt.Errorf("failed to fetch user: %w", err)
	}

	// Create or update user in database
	user, err := s.createOrUpdateUser(ctx, twitchUser)
	if err != nil {
		return nil, fmt.Errorf("failed to create/update user: %w", err)
	}

	// Check if user is banned
	if user.IsBanned {
		return nil, ErrUserBanned
	}

	return user, nil
}

// GenerateTokensForUser issues fresh tokens for an existing user (used by non-production test logins)
func (s *AuthService) GenerateTokensForUser(ctx context.Context, user *models.User) (string, string, error) {
	return s.generateTokens(ctx, user)
}

// GetUserByID returns a user by UUID
func (s *AuthService) GetUserByID(ctx context.Context, id uuid.UUID) (*models.User, error) {
	return s.userRepo.GetByID(ctx, id)
}

// GetUserByUsername returns a user by username (case-insensitive)
func (s *AuthService) GetUserByUsername(ctx context.Context, username string) (*models.User, error) {
	return s.userRepo.GetByUsername(ctx, username)
}

// RefreshAccessToken refreshes an access token using a refresh token
func (s *AuthService) RefreshAccessToken(ctx context.Context, refreshToken string) (string, string, error) {
	// Validate refresh token
	_, err := s.jwtManager.ValidateRefreshToken(refreshToken)
	if err != nil {
		return "", "", fmt.Errorf("%w: %w", ErrRefreshRejected, err)
	}

	tokenHash := jwtpkg.HashToken(refreshToken)
	userID, expiresAt, _, err := s.refreshTokenRepo.GetByHash(ctx, tokenHash)
	if errors.Is(err, repository.ErrRefreshTokenNotFound) {
		return "", "", fmt.Errorf("%w: %w", ErrRefreshRejected, err)
	}
	if err != nil {
		return "", "", fmt.Errorf("failed to look up refresh token: %w", err)
	}

	if time.Now().After(expiresAt) {
		return "", "", fmt.Errorf("%w: expired", ErrRefreshRejected)
	}

	// Get user
	user, err := s.userRepo.GetByID(ctx, userID)
	if errors.Is(err, repository.ErrUserNotFound) {
		return "", "", fmt.Errorf("%w: %w", ErrRefreshRejected, err)
	}
	if err != nil {
		return "", "", fmt.Errorf("failed to load user: %w", err)
	}

	if user.IsBanned {
		return "", "", ErrUserBanned
	}

	// Generate new tokens (refresh token rotation)
	newAccessToken, err := s.jwtManager.GenerateAccessToken(user.ID, user.Role)
	if err != nil {
		return "", "", fmt.Errorf("failed to generate access token: %w", err)
	}

	newRefreshToken, err := s.jwtManager.GenerateRefreshToken(user.ID)
	if err != nil {
		return "", "", fmt.Errorf("failed to generate refresh token: %w", err)
	}

	newExpiresAt := time.Now().Add(7 * 24 * time.Hour)
	rotated, err := s.refreshTokenRepo.Rotate(ctx, user.ID, tokenHash, jwtpkg.HashToken(newRefreshToken), newExpiresAt, refreshRotationGrace)
	if err != nil {
		return "", "", fmt.Errorf("failed to rotate refresh token: %w", err)
	}
	if !rotated {
		return "", "", fmt.Errorf("%w: revoked", ErrRefreshRejected)
	}

	return newAccessToken, newRefreshToken, nil
}

// Logout revokes a refresh token
func (s *AuthService) Logout(ctx context.Context, refreshToken string) error {
	tokenHash := jwtpkg.HashToken(refreshToken)
	return s.refreshTokenRepo.Revoke(ctx, tokenHash)
}

// GetUserFromToken retrieves a user from an access token
func (s *AuthService) GetUserFromToken(ctx context.Context, token string) (*models.User, error) {
	claims, err := s.jwtManager.ValidateAccessToken(token)
	if err != nil {
		return nil, err
	}

	user, err := s.userRepo.GetByID(ctx, claims.UserID)
	if err != nil {
		return nil, err
	}

	if user.IsBanned {
		return nil, ErrUserBanned
	}

	return user, nil
}

// IdentifyToken returns the account a session token belongs to, checking only
// its signature and expiry. It is meant for rate limiting, not authorization:
// it ignores bans and revocation.
func (s *AuthService) IdentifyToken(token string) (uuid.UUID, bool) {
	claims, err := s.jwtManager.ValidateToken(token)
	if err != nil {
		return uuid.Nil, false
	}
	return claims.UserID, claims.UserID != uuid.Nil
}

// generateTokens centralizes token generation + persistence for a user
func (s *AuthService) generateTokens(ctx context.Context, user *models.User) (string, string, error) {
	if user.IsBanned {
		return "", "", ErrUserBanned
	}

	// Update last login timestamp (best effort)
	_ = s.userRepo.UpdateLastLogin(ctx, user.ID)

	accessToken, err := s.jwtManager.GenerateAccessToken(user.ID, user.Role)
	if err != nil {
		return "", "", fmt.Errorf("failed to generate access token: %w", err)
	}

	refreshToken, err := s.jwtManager.GenerateRefreshToken(user.ID)
	if err != nil {
		return "", "", fmt.Errorf("failed to generate refresh token: %w", err)
	}

	tokenHash := jwtpkg.HashToken(refreshToken)
	expiresAt := time.Now().Add(7 * 24 * time.Hour)
	if err := s.refreshTokenRepo.Create(ctx, user.ID, tokenHash, expiresAt); err != nil {
		return "", "", fmt.Errorf("failed to store refresh token: %w", err)
	}

	return accessToken, refreshToken, nil
}

// exchangeCodeForToken exchanges an authorization code for an access token
func (s *AuthService) exchangeCodeForToken(code string) (string, error) {
	data := url.Values{}
	data.Set("client_id", s.cfg.Twitch.ClientID)
	data.Set("client_secret", s.cfg.Twitch.ClientSecret)
	data.Set("code", code)
	data.Set("grant_type", "authorization_code")
	data.Set("redirect_uri", s.cfg.Twitch.RedirectURI)

	req, err := http.NewRequest("POST", "https://id.twitch.tv/oauth2/token", strings.NewReader(data.Encode()))
	if err != nil {
		return "", err
	}

	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")

	client := &http.Client{Timeout: 10 * time.Second}
	resp, err := client.Do(req)
	if err != nil {
		return "", err
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK {
		body, _ := io.ReadAll(resp.Body)
		return "", fmt.Errorf("twitch token exchange failed: %s", string(body))
	}

	var tokenResp TwitchTokenResponse
	if err := json.NewDecoder(resp.Body).Decode(&tokenResp); err != nil {
		return "", err
	}

	return tokenResp.AccessToken, nil
}

// fetchTwitchUser fetches user information from Twitch API
func (s *AuthService) fetchTwitchUser(accessToken string) (*TwitchUser, error) {
	req, err := http.NewRequest("GET", "https://api.twitch.tv/helix/users", nil)
	if err != nil {
		return nil, err
	}

	req.Header.Set("Authorization", "Bearer "+accessToken)
	req.Header.Set("Client-Id", s.cfg.Twitch.ClientID)

	client := &http.Client{Timeout: 10 * time.Second}
	resp, err := client.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK {
		body, _ := io.ReadAll(resp.Body)
		return nil, fmt.Errorf("twitch user fetch failed: %s", string(body))
	}

	var result struct {
		Data []TwitchUser `json:"data"`
	}
	if err := json.NewDecoder(resp.Body).Decode(&result); err != nil {
		return nil, err
	}

	if len(result.Data) == 0 {
		return nil, errors.New("no user data returned from Twitch")
	}

	return &result.Data[0], nil
}

const (
	accountStatusActive    = "active"
	accountStatusUnclaimed = "unclaimed"
)

// activatesOnTwitchLogin reports whether a Twitch sign-in should turn this account active.
// Only unclaimed accounts change; pending and merged accounts keep their status.
func activatesOnTwitchLogin(user *models.User) bool {
	return user.AccountStatus == accountStatusUnclaimed
}

// createOrUpdateUser creates a new user or updates an existing one
func (s *AuthService) createOrUpdateUser(ctx context.Context, twitchUser *TwitchUser) (*models.User, error) {
	// Try to get existing user
	existingUser, err := s.userRepo.GetByTwitchID(ctx, twitchUser.ID)
	if err != nil && !errors.Is(err, repository.ErrUserNotFound) {
		return nil, err
	}
	if err == nil {
		return s.updateExistingUser(ctx, existingUser, twitchUser)
	}
	return s.createUserOrReread(ctx, twitchUser)
}

// updateExistingUser applies a Twitch sign-in to a user that already exists.
func (s *AuthService) updateExistingUser(ctx context.Context, existingUser *models.User, twitchUser *TwitchUser) (*models.User, error) {
	now := time.Now()
	existingUser.Username = twitchUser.Login
	existingUser.DisplayName = twitchUser.DisplayName
	existingUser.Email = &twitchUser.Email
	existingUser.AvatarURL = &twitchUser.ProfileImageURL
	if twitchUser.Description != "" {
		existingUser.Bio = &twitchUser.Description
	}
	existingUser.LastLoginAt = &now

	if err := s.userRepo.Update(ctx, existingUser); err != nil {
		return nil, err
	}

	// Signing in with Twitch proves ownership of an account that clip sync created
	if activatesOnTwitchLogin(existingUser) {
		if err := s.userRepo.UpdateAccountStatus(ctx, existingUser.ID, accountStatusActive); err != nil {
			return nil, err
		}
		existingUser.AccountStatus = accountStatusActive
	}

	return existingUser, nil
}

// createUserOrReread creates the user for a first Twitch sign-in. When a
// concurrent callback created it first, the unique index on twitch_id rejects
// the insert; the user is then read back and signed in as an existing user.
func (s *AuthService) createUserOrReread(ctx context.Context, twitchUser *TwitchUser) (*models.User, error) {
	now := time.Now()
	twitchID := twitchUser.ID
	user := &models.User{
		ID:            uuid.New(),
		TwitchID:      &twitchID,
		Username:      twitchUser.Login,
		DisplayName:   twitchUser.DisplayName,
		Email:         &twitchUser.Email,
		AvatarURL:     &twitchUser.ProfileImageURL,
		Role:          "user",
		AccountStatus: "active",
		KarmaPoints:   s.cfg.Karma.InitialKarmaPoints,
		IsBanned:      false,
		LastLoginAt:   &now,
	}

	if twitchUser.Description != "" {
		user.Bio = &twitchUser.Description
	}

	if err := s.userRepo.Create(ctx, user); err != nil {
		if !repository.IsUniqueViolation(err) {
			return nil, err
		}
		existing, getErr := s.userRepo.GetByTwitchID(ctx, twitchUser.ID)
		if getErr != nil {
			return nil, fmt.Errorf("re-read user after duplicate create: %w", getErr)
		}
		return s.updateExistingUser(ctx, existing, twitchUser)
	}

	return user, nil
}

// generateRandomState generates a cryptographically secure random state
func generateRandomState() (string, error) {
	b := make([]byte, 32)
	if _, err := rand.Read(b); err != nil {
		return "", err
	}
	return base64.URLEncoding.EncodeToString(b), nil
}

// verifyPKCE verifies the code verifier against the code challenge
func verifyPKCE(codeVerifier, codeChallenge, codeChallengeMethod string) error {
	if codeChallengeMethod != "S256" {
		return errors.New("unsupported code challenge method")
	}

	// Compute SHA256 hash of code verifier
	hash := sha256.Sum256([]byte(codeVerifier))

	// Base64URL encode the hash using the package-level encoder
	computed := base64URLEncoder.EncodeToString(hash[:])

	// Compare with provided challenge
	if computed != codeChallenge {
		return errors.New("code verifier does not match challenge")
	}

	return nil
}
