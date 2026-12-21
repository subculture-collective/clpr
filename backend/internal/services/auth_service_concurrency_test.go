package services

import (
	"context"
	"errors"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgconn"

	"git.subcult.tv/subculture-collective/clpr/config"
	"git.subcult.tv/subculture-collective/clpr/internal/models"
	"git.subcult.tv/subculture-collective/clpr/internal/repository"
	jwtpkg "git.subcult.tv/subculture-collective/clpr/pkg/jwt"
)

// fakeUserStore behaves like the users table: one row per Twitch ID, with a
// unique violation on a second insert.
type fakeUserStore struct {
	mu         sync.Mutex
	byTwitchID map[string]*models.User
	getErr     error
	creates    int
	// barrier makes every caller finish its lookup before any insert starts.
	barrier *sync.WaitGroup
}

func (f *fakeUserStore) GetByTwitchID(_ context.Context, id string) (*models.User, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.getErr != nil {
		return nil, f.getErr
	}
	if u, ok := f.byTwitchID[id]; ok {
		cp := *u
		return &cp, nil
	}
	return nil, repository.ErrUserNotFound
}

func (f *fakeUserStore) Create(_ context.Context, u *models.User) error {
	if f.barrier != nil {
		f.barrier.Wait()
	}
	f.mu.Lock()
	defer f.mu.Unlock()
	if _, ok := f.byTwitchID[*u.TwitchID]; ok {
		return &pgconn.PgError{Code: "23505", ConstraintName: "idx_users_twitch_id_unique"}
	}
	f.creates++
	cp := *u
	f.byTwitchID[*u.TwitchID] = &cp
	return nil
}

func (f *fakeUserStore) Update(context.Context, *models.User) error { return nil }
func (f *fakeUserStore) UpdateAccountStatus(context.Context, uuid.UUID, string) error {
	return nil
}
func (f *fakeUserStore) GetByID(context.Context, uuid.UUID) (*models.User, error) {
	return nil, repository.ErrUserNotFound
}
func (f *fakeUserStore) GetByUsername(context.Context, string) (*models.User, error) {
	return nil, repository.ErrUserNotFound
}
func (f *fakeUserStore) UpdateLastLogin(context.Context, uuid.UUID) error { return nil }

func TestCreateOrUpdateUserConcurrentFirstLogin(t *testing.T) {
	const callers = 8
	var barrier sync.WaitGroup
	barrier.Add(1)
	store := &fakeUserStore{byTwitchID: map[string]*models.User{}, barrier: &barrier}
	svc := &AuthService{cfg: &config.Config{}, userRepo: store}

	var wg sync.WaitGroup
	errs := make([]error, callers)
	users := make([]*models.User, callers)
	var started atomic.Int32
	for i := 0; i < callers; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			started.Add(1)
			users[i], errs[i] = svc.createOrUpdateUser(context.Background(), &TwitchUser{ID: "42", Login: "new", DisplayName: "New"})
		}()
	}
	// Let the callers reach Create, then release them together.
	for started.Load() < callers {
		time.Sleep(time.Millisecond)
	}
	time.Sleep(50 * time.Millisecond)
	barrier.Done()
	wg.Wait()

	for i, err := range errs {
		if err != nil {
			t.Fatalf("caller %d: %v", i, err)
		}
		if users[i] == nil || users[i].TwitchID == nil || *users[i].TwitchID != "42" {
			t.Fatalf("caller %d: unexpected user %+v", i, users[i])
		}
	}
	if store.creates != 1 {
		t.Fatalf("creates = %d, want 1", store.creates)
	}
}

func TestCreateOrUpdateUserReturnsLookupErrors(t *testing.T) {
	boom := errors.New("connection reset")
	store := &fakeUserStore{byTwitchID: map[string]*models.User{}, getErr: boom}
	svc := &AuthService{cfg: &config.Config{}, userRepo: store}
	if _, err := svc.createOrUpdateUser(context.Background(), &TwitchUser{ID: "7"}); !errors.Is(err, boom) {
		t.Fatalf("err = %v, want %v", err, boom)
	}
	if store.creates != 0 {
		t.Fatalf("created a user after a lookup failure")
	}
}

// fakeRefreshTokenStore models refresh_tokens with a conditional revoke.
type fakeRefreshTokenStore struct {
	mu        sync.Mutex
	userID    uuid.UUID
	revoked   bool
	revokedAt time.Time
	created   int
	revokeErr error
	signedOut bool
}

func (f *fakeRefreshTokenStore) Create(context.Context, uuid.UUID, string, time.Time) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.created++
	return nil
}

func (f *fakeRefreshTokenStore) CreateSuccessor(ctx context.Context, id uuid.UUID, _, hash string, at time.Time) (bool, error) {
	if f.signedOut {
		return false, nil
	}
	return true, f.Create(ctx, id, hash, at)
}

func (f *fakeRefreshTokenStore) RevokeAllForUser(context.Context, uuid.UUID) error { return nil }

func (f *fakeRefreshTokenStore) GetByHash(context.Context, string) (uuid.UUID, time.Time, bool, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.userID, time.Now().Add(time.Hour), f.revoked, nil
}

func (f *fakeRefreshTokenStore) Revoke(context.Context, string) error { return nil }

func (f *fakeRefreshTokenStore) RevokeIfActive(context.Context, string) (bool, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.revokeErr != nil {
		return false, f.revokeErr
	}
	if f.revoked {
		return false, nil
	}
	f.revoked, f.revokedAt = true, time.Now()
	return true, nil
}

func (f *fakeRefreshTokenStore) RevokedWithin(_ context.Context, _ string, w time.Duration) (bool, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.revoked && time.Since(f.revokedAt) < w, nil
}

type userByID struct {
	fakeUserStore
	user *models.User
}

func (u *userByID) GetByID(context.Context, uuid.UUID) (*models.User, error) { return u.user, nil }

func newRefreshTestService(t *testing.T, tokens *fakeRefreshTokenStore) (*AuthService, string) {
	t.Helper()
	key, _, err := jwtpkg.GenerateRSAKeyPair()
	if err != nil {
		t.Fatal(err)
	}
	mgr, err := jwtpkg.NewManager(key)
	if err != nil {
		t.Fatal(err)
	}
	user := &models.User{ID: uuid.New(), Role: "user"}
	tokens.userID = user.ID
	refresh, err := mgr.GenerateRefreshToken(user.ID)
	if err != nil {
		t.Fatal(err)
	}
	svc := &AuthService{cfg: &config.Config{}, userRepo: &userByID{user: user}, refreshTokenRepo: tokens, jwtManager: mgr}
	return svc, refresh
}

func TestRefreshAccessTokenConcurrentTabsBothSucceed(t *testing.T) {
	tokens := &fakeRefreshTokenStore{}
	svc, refresh := newRefreshTestService(t, tokens)

	const tabs = 6
	var wg sync.WaitGroup
	errs := make([]error, tabs)
	for i := 0; i < tabs; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			_, _, errs[i] = svc.RefreshAccessToken(context.Background(), refresh)
		}()
	}
	wg.Wait()
	for i, err := range errs {
		if err != nil {
			t.Fatalf("tab %d: %v", i, err)
		}
	}
}

func TestRefreshAccessTokenRejectsOldRevokedToken(t *testing.T) {
	tokens := &fakeRefreshTokenStore{revoked: true, revokedAt: time.Now().Add(-time.Minute)}
	svc, refresh := newRefreshTestService(t, tokens)
	if _, _, err := svc.RefreshAccessToken(context.Background(), refresh); !errors.Is(err, ErrRefreshRejected) {
		t.Fatalf("token revoked a minute ago: err = %v, want ErrRefreshRejected", err)
	}
	if tokens.created != 0 {
		t.Fatal("issued a refresh token for a revoked one")
	}
}

func TestRefreshAccessTokenReportsRevokeError(t *testing.T) {
	boom := errors.New("db down")
	tokens := &fakeRefreshTokenStore{revokeErr: boom}
	svc, refresh := newRefreshTestService(t, tokens)
	if _, _, err := svc.RefreshAccessToken(context.Background(), refresh); !errors.Is(err, boom) || errors.Is(err, ErrRefreshRejected) {
		t.Fatalf("err = %v, want a temporary %v", err, boom)
	}
	if tokens.created != 0 {
		t.Fatal("stored a new token although revoke failed")
	}
}

func TestRefreshAccessTokenLosesToSignOutEverywhere(t *testing.T) {
	tokens := &fakeRefreshTokenStore{signedOut: true}
	svc, refresh := newRefreshTestService(t, tokens)
	if _, _, err := svc.RefreshAccessToken(context.Background(), refresh); !errors.Is(err, ErrRefreshRejected) {
		t.Fatalf("err = %v, want ErrRefreshRejected", err)
	}
}
