package services

import (
	"context"
	"errors"
	"regexp"
	"time"

	"git.subcult.tv/subculture-collective/clpr/internal/models"
)

const (
	// Native sign-ins have their own keys, so a website sign-in can never be
	// read as a native one, whatever values its request carried.
	nativeOAuthStatePrefix = "oauth:native-state:"

	// nativeOAuthSeenPrefix remembers that an app used a state, for longer than
	// the sign-in lasts. A late answer still returns to the app, and the state
	// cannot be used again.
	nativeOAuthSeenPrefix = "oauth:native-seen:"
	nativeOAuthSeenTTL    = time.Hour

	// nativeMFALoginChallengeKeyPrefix keeps challenges whose token goes to an
	// app apart from the ones held in a website cookie.
	nativeMFALoginChallengeKeyPrefix = "mfa:login-native:"
)

// ErrInvalidNativeSignIn is returned when an app starts a sign-in with an
// unknown client, a weak state or anything but an S256 challenge.
var ErrInvalidNativeSignIn = errors.New("invalid native sign-in request")

// ErrNotNativeSignIn is returned when no app has a sign-in waiting with this
// state.
var ErrNotNativeSignIn = errors.New("not a native sign-in")

var (
	nativeState     = regexp.MustCompile(`^[A-Za-z0-9_-]{32,128}$`)
	nativeChallenge = regexp.MustCompile(`^[A-Za-z0-9_-]{43}$`)
)

// GenerateNativeAuthURL starts a sign-in for one of the CLPR apps and returns
// the Twitch address to open. A state already in use is refused.
func (s *AuthService) GenerateNativeAuthURL(ctx context.Context, client, state, codeChallenge, codeChallengeMethod string) (string, error) {
	if (client != "ios" && client != "android") || !nativeState.MatchString(state) ||
		codeChallengeMethod != "S256" || !nativeChallenge.MatchString(codeChallenge) {
		return "", ErrInvalidNativeSignIn
	}
	// Taking over a state the website is using would send its code to the app.
	if _, err := oauthState(s.redis.Get(ctx, "oauth:state:"+state)); err == nil {
		return "", ErrInvalidNativeSignIn
	} else if !errors.Is(err, ErrInvalidState) {
		return "", err
	}
	unused, err := s.redis.SetNX(ctx, nativeOAuthSeenPrefix+state, client, nativeOAuthSeenTTL)
	if err != nil {
		return "", ErrOAuthUnavailable
	}
	if !unused {
		return "", ErrInvalidNativeSignIn
	}
	if err := s.redis.Set(ctx, nativeOAuthStatePrefix+state, codeChallenge, oauthStateTTL); err != nil {
		return "", ErrOAuthUnavailable
	}
	return s.twitchAuthURL(state), nil
}

// IsNativeSignIn reports whether an app started the sign-in with this state,
// even if that sign-in has ended.
func (s *AuthService) IsNativeSignIn(ctx context.Context, state string) (bool, error) {
	_, err := oauthState(s.redis.Get(ctx, nativeOAuthSeenPrefix+state))
	if errors.Is(err, ErrInvalidState) {
		return false, nil
	}
	return err == nil, err
}

func nativeSignIn(state, codeChallenge string) string { return "native|" + state + "|" + codeChallenge }

// BindNativeCode is BindCode for a sign-in that an app started.
func (s *AuthService) BindNativeCode(ctx context.Context, code, state string) error {
	_, err := s.bindCode(ctx, code, nativeOAuthStatePrefix+state, func(value string) string { return nativeSignIn(state, value) })
	return err
}

// CancelNativeSignIn ends a sign-in that Twitch did not approve.
func (s *AuthService) CancelNativeSignIn(ctx context.Context, state string) {
	_, _ = s.redis.GetDel(ctx, nativeOAuthStatePrefix+state)
}

// AuthenticateNativeCallback finishes the Twitch exchange for a sign-in that
// an app started. It returns ErrNotNativeSignIn when no app started this one.
func (s *AuthService) AuthenticateNativeCallback(ctx context.Context, code, state, codeVerifier string) (*models.User, error) {
	// One operation reads and removes the state, so the same code sent twice
	// at once completes at most one sign-in.
	codeChallenge, err := oauthState(s.redis.GetDel(ctx, nativeOAuthStatePrefix+state))
	if errors.Is(err, ErrInvalidState) {
		return nil, ErrNotNativeSignIn
	}
	if err != nil {
		return nil, err
	}
	if verifyPKCE(codeVerifier, codeChallenge, "S256") != nil {
		return nil, ErrInvalidCodeVerifier
	}
	return s.authenticateWithTwitch(ctx, code, nativeSignIn(state, codeChallenge))
}

// LogoutEverywhere ends every session of a user. Access tokens already issued
// keep working until they expire, at most 15 minutes later.
func (s *AuthService) LogoutEverywhere(ctx context.Context, user *models.User) error {
	return s.refreshTokenRepo.RevokeAllForUser(ctx, user.ID)
}

// NewNativeMFALoginChallengeStore creates the store for challenges whose token
// is returned to an app. A website challenge does not resolve in it.
func NewNativeMFALoginChallengeStore(kv MFAChallengeKV) *MFALoginChallengeStore {
	return &MFALoginChallengeStore{kv: kv, ttl: MFALoginChallengeTTL, prefix: nativeMFALoginChallengeKeyPrefix}
}

const oauthStateTTL = 5 * time.Minute
