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
	"git.subcult.tv/subculture-collective/clpr/internal/search"
	"git.subcult.tv/subculture-collective/clpr/internal/services"
	"git.subcult.tv/subculture-collective/clpr/internal/testutil"
	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
)

// Search, collections and a profile's lists say what the viewer did with each
// clip, and a profile lists hidden clips only for its owner and staff.
func TestPlainClipListsIncludeTheViewersReactions(t *testing.T) {
	gin.SetMode(gin.TestMode)
	ctx := context.Background()
	pool := testutil.SetupTestDB(t)
	testutil.TruncateTables(t, pool, "clips", "votes", "favorites", "users", "playlists")

	clipRepo := repository.NewClipRepository(pool)
	userRepo := repository.NewUserRepository(pool)
	viewer, other := testutil.TestUser(), testutil.TestAdminUser()
	other.Role = models.RoleUser
	for _, user := range []*models.User{viewer, other} {
		require.NoError(t, userRepo.Create(ctx, user))
	}
	shown, hidden := testutil.TestClip(), testutil.TestClip()
	shown.Title = "Zebra crossing"
	for _, clip := range []*models.Clip{shown, hidden} {
		clip.TwitchClipID = clip.ID.String()
		require.NoError(t, clipRepo.Create(ctx, clip))
	}
	listID := uuid.New()
	for _, statement := range []struct {
		query string
		args  []any
	}{
		{"UPDATE clips SET submitted_by_user_id = $1", []any{viewer.ID}},
		{"UPDATE clips SET is_hidden = true WHERE id = $1", []any{hidden.ID}},
		{"INSERT INTO votes (user_id, clip_id, vote_type) VALUES ($1, $2, 1)", []any{viewer.ID, shown.ID}},
		{"INSERT INTO favorites (user_id, clip_id) VALUES ($1, $2)", []any{viewer.ID, shown.ID}},
		{"INSERT INTO playlists (id, user_id, title, visibility) VALUES ($1, $2, 'Fixture', 'public')", []any{listID, viewer.ID}},
		{"INSERT INTO playlist_items (playlist_id, clip_id, order_index) VALUES ($1, $2, 0)", []any{listID, shown.ID}},
	} {
		_, err := pool.Exec(ctx, statement.query, statement.args...)
		require.NoError(t, err, statement.query)
	}

	users := map[string]*models.User{"viewer": viewer, "other": other}
	router := gin.New()
	router.Use(func(c *gin.Context) {
		if user := users[c.GetHeader("X-Viewer")]; user != nil {
			c.Set("user_id", user.ID)
			c.Set("user_role", user.Role)
			c.Set("user", user)
		}
	})
	searching := search.NewHandler(search.NewRepository(pool))
	searching.AddReactions = func(ctx context.Context, clips []models.Clip, viewer *uuid.UUID) {
		services.AddReactions(ctx, clipRepo, clips, viewer)
	}
	profiles := NewUserHandler(clipRepo, repository.NewVoteRepository(pool), nil, userRepo, nil, nil)
	router.GET("/search", searching.Search)
	router.GET("/lists/:id/clips", NewDiscoveryListHandler(repository.NewDiscoveryListRepository(pool), nil).GetDiscoveryListClips)
	router.GET("/users/:id/clips", profiles.GetUserClips)
	router.GET("/users/:id/upvoted", profiles.GetUserUpvotedClips)

	type clip struct {
		ID          uuid.UUID `json:"id"`
		UserVote    *int      `json:"user_vote"`
		IsFavorited *bool     `json:"is_favorited"`
	}
	profile := "/users/" + viewer.ID.String()
	for _, path := range []string{"/search?q=zebra", "/lists/" + listID.String() + "/clips", profile + "/clips", profile + "/upvoted"} {
		for _, name := range []string{"viewer", "other", ""} {
			request := httptest.NewRequest(http.MethodGet, path, nil)
			request.Header.Set("X-Viewer", name)
			response := httptest.NewRecorder()
			router.ServeHTTP(response, request)
			require.Equal(t, http.StatusOK, response.Code, response.Body.String())
			var payload struct {
				Data, Clips []clip
				Results     struct{ Clips []clip }
			}
			require.NoError(t, json.Unmarshal(response.Body.Bytes(), &payload))
			byID := map[uuid.UUID]clip{}
			for _, found := range append(append(payload.Data, payload.Clips...), payload.Results.Clips...) {
				byID[found.ID] = found
			}
			found, ok := byID[shown.ID]
			require.True(t, ok, "%s for %q: %s", path, name, response.Body.String())
			_, seesHidden := byID[hidden.ID]
			require.Equal(t, name == "viewer" && path == profile+"/clips", seesHidden, "%s for %q", path, name)
			if name == "" {
				require.Nil(t, found.IsFavorited, path)
			} else {
				require.NotNil(t, found.IsFavorited, "%s for %q", path, name)
				require.Equal(t, name == "viewer", *found.IsFavorited, "%s for %q", path, name)
			}
			require.Equal(t, name == "viewer", found.UserVote != nil && *found.UserVote == 1, "%s for %q", path, name)
		}
	}
}

// A badge carries its name everywhere it is listed.
func TestReputationNamesBadges(t *testing.T) {
	gin.SetMode(gin.TestMode)
	ctx := context.Background()
	pool := testutil.SetupTestDB(t)
	testutil.TruncateTables(t, pool, "users", "user_badges")
	userRepo := repository.NewUserRepository(pool)
	user := testutil.TestUser()
	require.NoError(t, userRepo.Create(ctx, user))
	for _, badge := range []string{"veteran", "no-such-badge"} {
		_, err := pool.Exec(ctx, "INSERT INTO user_badges (user_id, badge_id) VALUES ($1, $2)", user.ID, badge)
		require.NoError(t, err)
	}
	handler := NewReputationHandler(services.NewReputationService(repository.NewReputationRepository(pool), userRepo), nil)
	router := gin.New()
	router.GET("/users/:id/reputation", handler.GetUserReputation)
	router.GET("/users/:id/badges", handler.GetUserBadges)
	for _, path := range []string{"/reputation", "/badges"} {
		response := httptest.NewRecorder()
		router.ServeHTTP(response, httptest.NewRequest(http.MethodGet, "/users/"+user.ID.String()+path, nil))
		var payload struct{ Badges []models.UserBadge }
		require.NoError(t, json.Unmarshal(response.Body.Bytes(), &payload), response.Body.String())
		require.Len(t, payload.Badges, 1, path)
		require.Equal(t, "Veteran", payload.Badges[0].Name, path)
		require.NotEmpty(t, payload.Badges[0].Description, path)
	}
}

// Administrators see who may not comment, so they can lift it.
func TestAdminSearchIncludesCommentLimits(t *testing.T) {
	ctx := context.Background()
	pool := testutil.SetupTestDB(t)
	testutil.TruncateTables(t, pool, "users")
	userRepo := repository.NewUserRepository(pool)
	user := testutil.TestUser()
	require.NoError(t, userRepo.Create(ctx, user))
	find := func() *models.User {
		found, _, err := userRepo.AdminSearchUsers(ctx, user.Username, "", "", 10, 0)
		require.NoError(t, err)
		require.Len(t, found, 1)
		return found[0]
	}
	_, err := pool.Exec(ctx, "UPDATE users SET comments_require_review = NULL")
	require.NoError(t, err)
	require.Nil(t, find().CommentSuspendedUntil)
	require.False(t, find().CommentsRequireReview)
	_, err = pool.Exec(ctx, "UPDATE users SET comments_require_review = true, comment_suspended_until = NOW() + INTERVAL '1 day'")
	require.NoError(t, err)
	require.NotNil(t, find().CommentSuspendedUntil)
	require.True(t, find().CommentsRequireReview)
}
