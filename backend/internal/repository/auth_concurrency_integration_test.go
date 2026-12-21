//go:build integration

package repository

import (
	"context"
	"sync"
	"testing"
	"time"

	"git.subcult.tv/subculture-collective/clpr/internal/models"
	"git.subcult.tv/subculture-collective/clpr/internal/testutil"
	"github.com/google/uuid"
)

func TestUserRepository_CreateReportsUniqueViolationForSameTwitchID(t *testing.T) {
	pool := testutil.SetupTestDB(t)
	ctx := context.Background()
	repo := NewUserRepository(pool)

	twitchID := "tw-race-" + uuid.NewString()
	t.Cleanup(func() { _, _ = pool.Exec(context.Background(), `DELETE FROM users WHERE twitch_id = $1`, twitchID) })

	const callers = 8
	var wg sync.WaitGroup
	errs := make([]error, callers)
	for i := 0; i < callers; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			id := uuid.New()
			tid := twitchID
			errs[i] = repo.Create(ctx, &models.User{
				ID: id, TwitchID: &tid, Username: "race-" + id.String()[:18], DisplayName: "Race", Role: "user",
			})
		}()
	}
	wg.Wait()

	ok := 0
	for i, err := range errs {
		switch {
		case err == nil:
			ok++
		case !IsUniqueViolation(err):
			t.Fatalf("caller %d: %v is not a unique violation", i, err)
		}
	}
	if ok != 1 {
		t.Fatalf("successful inserts = %d, want 1", ok)
	}
	if _, err := repo.GetByTwitchID(ctx, twitchID); err != nil {
		t.Fatalf("GetByTwitchID after race: %v", err)
	}
}

func TestRefreshTokenRepository_RevokeIfActiveHasOneWinner(t *testing.T) {
	pool := testutil.SetupTestDB(t)
	ctx := context.Background()
	users := NewUserRepository(pool)
	tokens := NewRefreshTokenRepository(pool)

	userID := uuid.New()
	tid := "tw-rt-" + userID.String()
	if err := users.Create(ctx, &models.User{ID: userID, TwitchID: &tid, Username: "rt-" + userID.String()[:18], DisplayName: "RT", Role: "user"}); err != nil {
		t.Fatalf("create user: %v", err)
	}
	t.Cleanup(func() { _, _ = pool.Exec(context.Background(), `DELETE FROM users WHERE id = $1`, userID) })

	hash := "hash-" + uuid.NewString()
	if err := tokens.Create(ctx, userID, hash, time.Now().Add(time.Hour)); err != nil {
		t.Fatalf("create token: %v", err)
	}
	if recent, err := tokens.RevokedWithin(ctx, hash, 10*time.Second); err != nil || recent {
		t.Fatalf("active token: RevokedWithin = %v, %v; want false, nil", recent, err)
	}

	const callers = 8
	var wg sync.WaitGroup
	won := make([]bool, callers)
	for i := 0; i < callers; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			var err error
			if won[i], err = tokens.RevokeIfActive(ctx, hash); err != nil {
				t.Errorf("RevokeIfActive: %v", err)
			}
		}()
	}
	wg.Wait()
	n := 0
	for _, w := range won {
		if w {
			n++
		}
	}
	if n != 1 {
		t.Fatalf("winners = %d, want 1", n)
	}

	// Revoked by logout: no replacement token, so no grace.
	if recent, err := tokens.RevokedWithin(ctx, hash, 10*time.Second); err != nil || recent {
		t.Fatalf("revoked without replacement: RevokedWithin = %v, %v; want false, nil", recent, err)
	}

	// Rotation: the replacement is created after the revoke.
	successor := "hash-" + uuid.NewString()
	if err := tokens.Create(ctx, userID, successor, time.Now().Add(time.Hour)); err != nil {
		t.Fatalf("create successor: %v", err)
	}
	if recent, err := tokens.RevokedWithin(ctx, hash, 10*time.Second); err != nil || !recent {
		t.Fatalf("just rotated: RevokedWithin = %v, %v; want true, nil", recent, err)
	}

	// Logging out the replacement ends the grace for the old token too.
	if err := tokens.Revoke(ctx, successor); err != nil {
		t.Fatalf("revoke successor: %v", err)
	}
	if recent, err := tokens.RevokedWithin(ctx, hash, 10*time.Second); err != nil || recent {
		t.Fatalf("replacement logged out: RevokedWithin = %v, %v; want false, nil", recent, err)
	}
	if _, err := pool.Exec(ctx, `UPDATE refresh_tokens SET is_revoked = false, revoked_at = NULL WHERE token_hash = $1`, successor); err != nil {
		t.Fatal(err)
	}
	if _, err := pool.Exec(ctx, `UPDATE refresh_tokens SET revoked_at = NOW() - interval '1 minute' WHERE token_hash = $1`, hash); err != nil {
		t.Fatal(err)
	}
	if recent, err := tokens.RevokedWithin(ctx, hash, 10*time.Second); err != nil || recent {
		t.Fatalf("revoked a minute ago: RevokedWithin = %v, %v; want false, nil", recent, err)
	}
	if recent, err := tokens.RevokedWithin(ctx, "missing-"+hash, 10*time.Second); err != nil || recent {
		t.Fatalf("unknown token: RevokedWithin = %v, %v; want false, nil", recent, err)
	}
}

func TestRefreshTokenRepository_RevokeAllForUserEndsEverySession(t *testing.T) {
	pool := testutil.SetupTestDB(t)
	ctx := context.Background()
	tokens := NewRefreshTokenRepository(pool)
	newUser := func() uuid.UUID {
		id := uuid.New()
		tid := "tw-all-" + id.String()
		if err := NewUserRepository(pool).Create(ctx, &models.User{ID: id, TwitchID: &tid, Username: "all-" + id.String()[:18], DisplayName: "All", Role: "user"}); err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { _, _ = pool.Exec(context.Background(), `DELETE FROM users WHERE id = $1`, id) })
		return id
	}
	userID, other := newUser(), newUser()
	active := func(id uuid.UUID) (n int) {
		if err := pool.QueryRow(ctx, `SELECT count(*) FROM refresh_tokens WHERE user_id = $1 AND NOT is_revoked`, id).Scan(&n); err != nil {
			t.Fatal(err)
		}
		return n
	}
	expires := time.Now().Add(time.Hour)
	if err := tokens.Create(ctx, other, "other-"+other.String(), expires); err != nil {
		t.Fatal(err)
	}

	// Refreshes that race a sign-out everywhere must not leave a session behind.
	for round := 0; round < 25; round++ {
		const sessions = 4
		hashes := make([]string, sessions)
		for i := range hashes {
			hashes[i] = "all-" + uuid.NewString()
			if err := tokens.Create(ctx, userID, hashes[i], expires); err != nil {
				t.Fatal(err)
			}
		}
		var wg sync.WaitGroup
		for _, hash := range hashes {
			wg.Add(1)
			go func() {
				defer wg.Done()
				if _, err := tokens.RevokeIfActive(ctx, hash); err != nil {
					t.Error(err)
				}
				if _, err := tokens.CreateSuccessor(ctx, userID, hash, "next-"+uuid.NewString(), expires); err != nil {
					t.Error(err)
				}
			}()
		}
		if err := tokens.RevokeAllForUser(ctx, userID); err != nil {
			t.Fatal(err)
		}
		wg.Wait()
		if n := active(userID); n != 0 {
			t.Fatalf("round %d: %d sessions survived", round, n)
		}
	}
	if n := active(other); n != 1 {
		t.Fatalf("another user's sessions = %d, want 1", n)
	}

	// Signing in again at once must not revive a token that rotated just before.
	old := "all-" + uuid.NewString()
	if err := tokens.Create(ctx, userID, old, expires); err != nil {
		t.Fatal(err)
	}
	if _, err := tokens.RevokeIfActive(ctx, old); err != nil {
		t.Fatal(err)
	}
	if err := tokens.RevokeAllForUser(ctx, userID); err != nil {
		t.Fatal(err)
	}
	if err := tokens.Create(ctx, userID, "all-"+uuid.NewString(), expires); err != nil {
		t.Fatal(err)
	}
	if recent, err := tokens.RevokedWithin(ctx, old, 10*time.Second); err != nil || recent {
		t.Fatalf("old token after sign-out everywhere: RevokedWithin = %v, %v; want false, nil", recent, err)
	}
}
