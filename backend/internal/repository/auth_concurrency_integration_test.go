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

func TestRefreshTokenRepository_Rotate(t *testing.T) {
	pool := testutil.SetupTestDB(t)
	ctx := context.Background()
	tokens := NewRefreshTokenRepository(pool)

	userID := uuid.New()
	tid := "tw-rt-" + userID.String()
	if err := NewUserRepository(pool).Create(ctx, &models.User{ID: userID, TwitchID: &tid, Username: "rt-" + userID.String()[:18], DisplayName: "RT", Role: "user"}); err != nil {
		t.Fatalf("create user: %v", err)
	}
	t.Cleanup(func() { _, _ = pool.Exec(context.Background(), `DELETE FROM users WHERE id = $1`, userID) })

	const grace = 10 * time.Second
	expires := time.Now().Add(time.Hour)
	session := func() string {
		hash := "hash-" + uuid.NewString()
		if err := tokens.Create(ctx, userID, hash, expires); err != nil {
			t.Fatal(err)
		}
		return hash
	}
	rotate := func(hash string) (string, bool) {
		next := "hash-" + uuid.NewString()
		rotated, err := tokens.Rotate(ctx, userID, hash, next, expires, grace)
		if err != nil {
			t.Fatal(err)
		}
		return next, rotated
	}
	want := func(name, hash string, want bool) {
		t.Helper()
		if _, got := rotate(hash); got != want {
			t.Fatalf("%s: rotated = %v, want %v", name, got, want)
		}
	}

	// Refreshes with one token at once must all succeed.
	for round := 0; round < 25; round++ {
		hash := session()
		var wg sync.WaitGroup
		results := make([]bool, 4)
		for i := range results {
			wg.Add(1)
			go func() {
				defer wg.Done()
				var err error
				if results[i], err = tokens.Rotate(ctx, userID, hash, "hash-"+uuid.NewString(), expires, grace); err != nil {
					t.Error(err)
				}
			}()
		}
		wg.Wait()
		for _, ok := range results {
			if !ok {
				t.Fatalf("round %d: a concurrent refresh was refused", round)
			}
		}
	}

	// A failed insert must leave the old token usable.
	hash, taken := session(), session()
	if _, err := tokens.Rotate(ctx, userID, hash, taken, expires, grace); err == nil {
		t.Fatal("reused a token hash")
	}
	if _, _, revoked, err := tokens.GetByHash(ctx, hash); err != nil || revoked {
		t.Fatalf("after a failed rotation: revoked = %v, %v", revoked, err)
	}

	// Signing out ends the token and the one it replaced, and another session
	// that starts right after must not bring either back.
	old := session()
	middle, _ := rotate(old)
	current, _ := rotate(middle)
	if err := tokens.Revoke(ctx, current); err != nil {
		t.Fatal(err)
	}
	device := session()
	want("signed out", current, false)
	want("replaced, then signed out", middle, false)
	want("another device", device, true)
	want("replaced twice, then signed out", old, false)

	late := session()
	rotate(late)
	if _, err := pool.Exec(ctx, `UPDATE refresh_tokens SET revoked_at = NOW() - interval '1 minute' WHERE token_hash = $1`, late); err != nil {
		t.Fatal(err)
	}
	want("replaced a minute ago", late, false)
	want("unknown", "missing-"+late, false)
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
				if _, err := tokens.Rotate(ctx, userID, hash, "next-"+uuid.NewString(), expires, 10*time.Second); err != nil {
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
	if _, err := tokens.Rotate(ctx, userID, old, "all-"+uuid.NewString(), expires, 10*time.Second); err != nil {
		t.Fatal(err)
	}
	if err := tokens.RevokeAllForUser(ctx, userID); err != nil {
		t.Fatal(err)
	}
	if err := tokens.Create(ctx, userID, "all-"+uuid.NewString(), expires); err != nil {
		t.Fatal(err)
	}
	if rotated, err := tokens.Rotate(ctx, userID, old, "all-"+uuid.NewString(), expires, 10*time.Second); err != nil || rotated {
		t.Fatalf("old token after sign-out everywhere: rotated = %v, %v; want false, nil", rotated, err)
	}
}
