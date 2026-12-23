//go:build integration

package handlers

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"git.subcult.tv/subculture-collective/clpr/internal/models"
	"git.subcult.tv/subculture-collective/clpr/internal/repository"
	"git.subcult.tv/subculture-collective/clpr/internal/services"
	"git.subcult.tv/subculture-collective/clpr/internal/testutil"
	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
)

type settingsRepoReader struct {
	repo *repository.UserSettingsRepository
}

func (r settingsRepoReader) GetSettings(ctx context.Context, userID uuid.UUID) (*models.UserSettings, error) {
	return r.repo.GetByUserID(ctx, userID)
}

func TestProfilePrivacySettingsAreEnforced(t *testing.T) {
	pool := testutil.SetupTestDB(t)
	ctx := context.Background()
	gin.SetMode(gin.TestMode)

	suffix := uuid.NewString()[:8]
	createUser := func(name string, karma int) (uuid.UUID, string) {
		t.Helper()
		id, username := uuid.New(), name+"-"+suffix
		if _, err := pool.Exec(ctx, `
			INSERT INTO users (id, twitch_id, username, display_name, role, karma_points)
			VALUES ($1, $2, $3, $3, 'user', $4)`, id, uuid.NewString(), username, karma); err != nil {
			t.Fatalf("insert %s: %v", name, err)
		}
		t.Cleanup(func() { _, _ = pool.Exec(context.Background(), `DELETE FROM users WHERE id = $1`, id) })
		return id, username
	}
	owner, ownerName := createUser("pp-owner", 4321)
	follower, _ := createUser("pp-follower", 0)
	stranger, _ := createUser("pp-stranger", 0)
	if _, err := pool.Exec(ctx, `INSERT INTO user_follows (follower_id, following_id) VALUES ($1, $2)`, follower, owner); err != nil {
		t.Fatalf("insert follow: %v", err)
	}
	setPrivacy := func(visibility string, showKarma bool) {
		t.Helper()
		if _, err := pool.Exec(ctx, `
			INSERT INTO user_settings (user_id, profile_visibility, show_karma_publicly) VALUES ($1, $2, $3)
			ON CONFLICT (user_id) DO UPDATE SET profile_visibility = $2, show_karma_publicly = $3`,
			owner, visibility, showKarma); err != nil {
			t.Fatalf("set privacy: %v", err)
		}
	}

	userRepo := repository.NewUserRepository(pool)
	handler := &UserHandler{userRepo: userRepo}
	privacy := handler.ProfilePrivacy(settingsRepoReader{repository.NewUserSettingsRepository(pool)}, false)
	get := func(viewer uuid.UUID, path string) *httptest.ResponseRecorder {
		router := gin.New()
		identity := func(c *gin.Context) {
			if viewer != uuid.Nil {
				c.Set("user_id", viewer)
				c.Set("user_role", models.RoleUser)
			}
		}
		router.GET("/users/by-username/:username", identity, privacy, handler.GetUserByUsername)
		router.GET("/users/:id", identity, privacy, handler.GetUserProfile)
		rec := httptest.NewRecorder()
		router.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, path, nil))
		return rec
	}
	karmaOf := func(rec *httptest.ResponseRecorder) int {
		t.Helper()
		var body struct {
			Data struct {
				KarmaPoints int `json:"karma_points"`
			} `json:"data"`
		}
		if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
			t.Fatalf("decode %s: %v", rec.Body.String(), err)
		}
		return body.Data.KarmaPoints
	}
	byID := "/users/" + owner.String()
	byName := "/users/by-username/" + ownerName + "?full=true"

	setPrivacy("followers", true)
	for _, path := range []string{byID, byName} {
		if rec := get(uuid.Nil, path); rec.Code != http.StatusNotFound {
			t.Errorf("anonymous %s: status %d, want 404", path, rec.Code)
		}
		if rec := get(stranger, path); rec.Code != http.StatusNotFound {
			t.Errorf("stranger %s: status %d, want 404", path, rec.Code)
		}
		if rec := get(follower, path); rec.Code != http.StatusOK {
			t.Errorf("follower %s: status %d, want 200", path, rec.Code)
		}
	}

	setPrivacy("public", false)
	for _, path := range []string{byID, byName, "/users/by-username/" + ownerName} {
		rec := get(stranger, path)
		if rec.Code != http.StatusOK || karmaOf(rec) != 0 {
			t.Errorf("stranger %s: status %d karma %d, want 200 with hidden karma", path, rec.Code, karmaOf(rec))
		}
		rec = get(owner, path)
		if rec.Code != http.StatusOK || karmaOf(rec) != 4321 {
			t.Errorf("owner %s: status %d karma %d, want 200 with karma 4321", path, rec.Code, karmaOf(rec))
		}
	}
}

// The profile lists and reputation route ignored the owner's privacy settings,
// and reputation showed hidden karma and everyone's trust score.
func TestProfileListsAndReputationFollowPrivacy(t *testing.T) {
	pool := testutil.SetupTestDB(t)
	ctx := context.Background()
	gin.SetMode(gin.TestMode)

	suffix := uuid.NewString()[:8]
	createUser := func(name string) uuid.UUID {
		t.Helper()
		id := uuid.New()
		if _, err := pool.Exec(ctx, `
			INSERT INTO users (id, twitch_id, username, display_name, role, karma_points)
			VALUES ($1, $2, $3, $3, 'user', 4321)`, id, uuid.NewString(), name+"-"+suffix); err != nil {
			t.Fatalf("insert %s: %v", name, err)
		}
		t.Cleanup(func() { _, _ = pool.Exec(context.Background(), `DELETE FROM users WHERE id = $1`, id) })
		return id
	}
	owner, stranger := createUser("rp-owner"), createUser("rp-stranger")
	setPrivacy := func(visibility string, showKarma bool) {
		t.Helper()
		if _, err := pool.Exec(ctx, `
			INSERT INTO user_settings (user_id, profile_visibility, show_karma_publicly) VALUES ($1, $2, $3)
			ON CONFLICT (user_id) DO UPDATE SET profile_visibility = $2, show_karma_publicly = $3`,
			owner, visibility, showKarma); err != nil {
			t.Fatalf("set privacy: %v", err)
		}
	}

	userRepo := repository.NewUserRepository(pool)
	handler := &UserHandler{userRepo: userRepo}
	reputation := NewReputationHandler(services.NewReputationService(repository.NewReputationRepository(pool), userRepo), nil)
	privacy := handler.ProfilePrivacy(settingsRepoReader{repository.NewUserSettingsRepository(pool)}, false)
	get := func(viewer uuid.UUID, path string) *httptest.ResponseRecorder {
		router := gin.New()
		identity := func(c *gin.Context) {
			c.Set("user_id", viewer)
			c.Set("user_role", models.RoleUser)
		}
		router.GET("/users/:id/followers", identity, privacy, handler.GetUserFollowers)
		router.GET("/users/:id/following", identity, privacy, handler.GetUserFollowing)
		router.GET("/users/:id/reputation", identity, privacy, reputation.GetUserReputation)
		rec := httptest.NewRecorder()
		router.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, path, nil))
		return rec
	}
	base := "/users/" + owner.String()

	setPrivacy("private", true)
	for _, path := range []string{base + "/followers", base + "/following", base + "/reputation"} {
		if rec := get(stranger, path); rec.Code != http.StatusNotFound {
			t.Errorf("stranger %s on a private profile: status %d, want 404", path, rec.Code)
		}
		if rec := get(owner, path); rec.Code != http.StatusOK {
			t.Errorf("owner %s: status %d, want 200", path, rec.Code)
		}
	}

	setPrivacy("public", false)
	if _, err := pool.Exec(ctx, `
		INSERT INTO user_stats (user_id, trust_score, correct_reports, incorrect_reports) VALUES ($1, 70, 3, 1)
		ON CONFLICT (user_id) DO UPDATE SET trust_score = 70, correct_reports = 3, incorrect_reports = 1`, owner); err != nil {
		t.Fatalf("set stats: %v", err)
	}
	var rep models.UserReputation
	decode := func(rec *httptest.ResponseRecorder) {
		t.Helper()
		rep = models.UserReputation{}
		if rec.Code != http.StatusOK {
			t.Fatalf("reputation status %d: %s", rec.Code, rec.Body.String())
		}
		if err := json.Unmarshal(rec.Body.Bytes(), &rep); err != nil {
			t.Fatalf("decode %s: %v", rec.Body.String(), err)
		}
	}
	decode(get(stranger, base+"/reputation"))
	if rep.KarmaPoints != 0 || rep.Rank != "" || rep.TrustScore != 0 {
		t.Errorf("stranger sees karma %d rank %q trust %d, want all hidden", rep.KarmaPoints, rep.Rank, rep.TrustScore)
	}
	if rep.Stats == nil || rep.Stats.TrustScore != 0 || rep.Stats.CorrectReports != 0 || rep.Stats.IncorrectReports != 0 {
		t.Errorf("stranger sees stats %+v, want the trust score and report counts hidden", rep.Stats)
	}
	decode(get(owner, base+"/reputation"))
	if rep.KarmaPoints != 4321 || rep.Rank == "" {
		t.Errorf("owner sees karma %d rank %q, want 4321 and a rank", rep.KarmaPoints, rep.Rank)
	}
	if rep.Stats == nil || rep.Stats.TrustScore != 70 || rep.Stats.CorrectReports != 3 {
		t.Errorf("owner sees stats %+v, want their own", rep.Stats)
	}
}
