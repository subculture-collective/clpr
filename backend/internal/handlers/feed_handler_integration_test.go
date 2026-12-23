//go:build integration

package handlers

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"net/url"
	"testing"
	"time"

	"git.subcult.tv/subculture-collective/clpr/internal/middleware"
	"git.subcult.tv/subculture-collective/clpr/internal/models"
	"git.subcult.tv/subculture-collective/clpr/internal/repository"
	"git.subcult.tv/subculture-collective/clpr/internal/services"
	"git.subcult.tv/subculture-collective/clpr/internal/testutil"
	"git.subcult.tv/subculture-collective/clpr/internal/utils"
	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
)

func TestMainFeedIncludesAutomatedTwitchClips(t *testing.T) {
	gin.SetMode(gin.TestMode)
	pool := testutil.SetupTestDB(t)
	defer testutil.CleanupTestDB(t, pool)
	testutil.TruncateTables(t, pool, "clips", "votes", "favorites")

	clipRepo := repository.NewClipRepository(pool)
	voteRepo := repository.NewVoteRepository(pool)
	favoriteRepo := repository.NewFavoriteRepository(pool)
	feedService := services.NewFeedService(nil, clipRepo, nil, nil)
	handler := NewFeedHandler(feedService, nil, voteRepo, favoriteRepo, nil)

	automated := &models.Clip{
		ID:              uuid.New(),
		TwitchClipID:    "automated-main-feed-" + uuid.NewString(),
		TwitchClipURL:   "https://clips.twitch.tv/automated-main-feed",
		EmbedURL:        "https://clips.twitch.tv/embed?clip=automated-main-feed",
		Title:           "Automated clip appears in the main feed",
		CreatorName:     "creator",
		BroadcasterName: "broadcaster",
		BroadcasterID:   testutil.StringPtr("12345"),
		CreatedAt:       time.Now(),
		ImportedAt:      time.Now(),
	}
	if err := clipRepo.Create(context.Background(), automated); err != nil {
		t.Fatalf("create automated clip: %v", err)
	}

	router := gin.New()
	router.GET("/api/v1/feeds/clips", handler.GetFilteredClips)
	request := httptest.NewRequest(http.MethodGet, "/api/v1/feeds/clips?limit=20&sort=new", nil)
	response := httptest.NewRecorder()
	router.ServeHTTP(response, request)

	if response.Code != http.StatusOK {
		t.Fatalf("status = %d, want 200: %s", response.Code, response.Body.String())
	}
	var payload struct {
		Clips []models.Clip `json:"clips"`
	}
	if err := json.Unmarshal(response.Body.Bytes(), &payload); err != nil {
		t.Fatalf("decode response: %v", err)
	}
	if len(payload.Clips) != 1 || payload.Clips[0].ID != automated.ID {
		t.Fatalf("main feed clips = %#v, want automated clip %s", payload.Clips, automated.ID)
	}
}

func TestMainFeedFiltersClipsByFlatTagParameter(t *testing.T) {
	gin.SetMode(gin.TestMode)
	pool := testutil.SetupTestDB(t)
	defer testutil.CleanupTestDB(t, pool)
	testutil.TruncateTables(t, pool, "clips", "tags", "votes", "favorites")

	clipRepo := repository.NewClipRepository(pool)
	tagRepo := repository.NewTagRepository(pool)
	voteRepo := repository.NewVoteRepository(pool)
	favoriteRepo := repository.NewFavoriteRepository(pool)
	feedService := services.NewFeedService(nil, clipRepo, nil, nil)
	handler := NewFeedHandler(feedService, nil, voteRepo, favoriteRepo, nil)

	tag := &models.Tag{
		ID: uuid.New(), Name: "Highlights", Slug: "content/highlights", CreatedAt: time.Now(),
	}
	if err := tagRepo.Create(context.Background(), tag); err != nil {
		t.Fatalf("create tag: %v", err)
	}

	newClip := func(title string) *models.Clip {
		return &models.Clip{
			ID: uuid.New(), TwitchClipID: uuid.NewString(),
			TwitchClipURL: "https://clips.twitch.tv/" + title,
			EmbedURL:      "https://clips.twitch.tv/embed?clip=" + title,
			Title:         title, CreatorName: "creator", BroadcasterName: "broadcaster",
			CreatedAt: time.Now(), ImportedAt: time.Now(),
		}
	}
	tagged := newClip("tagged")
	untagged := newClip("untagged")
	for _, clip := range []*models.Clip{tagged, untagged} {
		if err := clipRepo.Create(context.Background(), clip); err != nil {
			t.Fatalf("create clip %s: %v", clip.Title, err)
		}
	}
	if err := clipRepo.AddTagBySlug(context.Background(), tagged.ID, tag.Slug); err != nil {
		t.Fatalf("tag clip: %v", err)
	}

	router := gin.New()
	router.Use(middleware.InputValidationMiddleware())
	router.GET("/api/v1/feeds/clips", handler.GetFilteredClips)
	request := httptest.NewRequest(http.MethodGet, "/api/v1/feeds/clips?limit=20&sort=new&tag=content%2Fhighlights", nil)
	response := httptest.NewRecorder()
	router.ServeHTTP(response, request)

	if response.Code != http.StatusOK {
		t.Fatalf("status = %d, want 200: %s", response.Code, response.Body.String())
	}
	var payload struct {
		Clips []models.Clip `json:"clips"`
	}
	if err := json.Unmarshal(response.Body.Bytes(), &payload); err != nil {
		t.Fatalf("decode response: %v", err)
	}
	if len(payload.Clips) != 1 || payload.Clips[0].ID != tagged.ID {
		t.Fatalf("filtered clips = %#v, want only %s", payload.Clips, tagged.ID)
	}
}

func TestTrendingFeedRefreshesPersonalizedAutoShuffleAndKeepsCursorStable(t *testing.T) {
	gin.SetMode(gin.TestMode)
	pool := testutil.SetupTestDB(t)
	defer testutil.CleanupTestDB(t, pool)
	testutil.TruncateTables(t, pool, "clips", "votes", "favorites")

	clipRepo := repository.NewClipRepository(pool)
	voteRepo := repository.NewVoteRepository(pool)
	favoriteRepo := repository.NewFavoriteRepository(pool)
	feedService := services.NewFeedService(nil, clipRepo, nil, nil)
	handler := NewFeedHandler(feedService, nil, voteRepo, favoriteRepo, nil)
	createdAt := time.Now().Add(-6 * time.Hour)
	for i := 0; i < 25; i++ {
		clip := &models.Clip{
			ID: uuid.New(), TwitchClipID: uuid.NewString(),
			TwitchClipURL: "https://clips.twitch.tv/personalized", EmbedURL: "https://clips.twitch.tv/embed?clip=personalized",
			Title: "Personalized automated clip", CreatorName: "creator", BroadcasterName: "broadcaster",
			ViewCount: 100, CreatedAt: createdAt, ImportedAt: time.Now(),
		}
		if err := clipRepo.Create(context.Background(), clip); err != nil {
			t.Fatalf("create automated clip %d: %v", i, err)
		}
	}
	if _, err := clipRepo.UpdateTrendingScores(context.Background()); err != nil {
		t.Fatalf("update trending scores: %v", err)
	}

	router := gin.New()
	viewerID := uuid.New()
	router.Use(func(c *gin.Context) {
		c.Set("user_id", viewerID)
		c.Next()
	})
	router.GET("/api/v1/feeds/clips", handler.GetFilteredClips)
	type feedPayload struct {
		Clips      []models.Clip `json:"clips"`
		Pagination struct {
			Cursor string `json:"cursor"`
		} `json:"pagination"`
	}
	requestFeed := func(path string) feedPayload {
		request := httptest.NewRequest(http.MethodGet, path, nil)
		response := httptest.NewRecorder()
		router.ServeHTTP(response, request)
		if response.Code != http.StatusOK {
			t.Fatalf("status = %d, want 200: %s", response.Code, response.Body.String())
		}
		var payload feedPayload
		if err := json.Unmarshal(response.Body.Bytes(), &payload); err != nil {
			t.Fatalf("decode response: %v", err)
		}
		return payload
	}

	first := requestFeed("/api/v1/feeds/clips?limit=10&sort=trending")
	refreshed := requestFeed("/api/v1/feeds/clips?limit=10&sort=trending")
	firstCursor, err := utils.DecodeCursor(first.Pagination.Cursor)
	if err != nil {
		t.Fatalf("decode first cursor: %v", err)
	}
	refreshedCursor, err := utils.DecodeCursor(refreshed.Pagination.Cursor)
	if err != nil {
		t.Fatalf("decode refreshed cursor: %v", err)
	}
	if firstCursor.ShuffleSeed == refreshedCursor.ShuffleSeed {
		t.Fatal("refresh reused the previous feed-session seed")
	}
	orderChanged := false
	for i := range first.Clips {
		if first.Clips[i].ID != refreshed.Clips[i].ID {
			orderChanged = true
			break
		}
	}
	if !orderChanged {
		t.Fatal("refresh produced the same automated clip order")
	}

	next := requestFeed("/api/v1/feeds/clips?limit=10&sort=trending&cursor=" + url.QueryEscape(first.Pagination.Cursor))
	seen := make(map[uuid.UUID]struct{}, len(first.Clips))
	for _, clip := range first.Clips {
		seen[clip.ID] = struct{}{}
	}
	for _, clip := range next.Clips {
		if _, duplicate := seen[clip.ID]; duplicate {
			t.Fatalf("clip %s repeated across cursor pages", clip.ID)
		}
	}
}

// The Following feed and a topic's clips say what the viewer did with each clip.
func TestFollowingFeedAndTopicClipsIncludeTheViewersReactions(t *testing.T) {
	gin.SetMode(gin.TestMode)
	ctx := context.Background()
	pool := testutil.SetupTestDB(t)
	testutil.TruncateTables(t, pool, "clips", "votes", "favorites", "users", "categories", "broadcaster_follows", "user_blocks")

	clipRepo := repository.NewClipRepository(pool)
	userRepo := repository.NewUserRepository(pool)
	viewer, blocked := testutil.TestUser(), testutil.TestAdminUser()
	for _, user := range []*models.User{viewer, blocked} {
		if err := userRepo.Create(ctx, user); err != nil {
			t.Fatalf("create user: %v", err)
		}
	}
	// Twitch's own clips have no submitter. Blocking somebody must not hide them.
	automated, hidden := testutil.TestClip(), testutil.TestClip()
	automated.CreatedAt = time.Now()
	topicID := uuid.New()
	for _, clip := range []*models.Clip{automated, hidden} {
		clip.TwitchClipID, clip.BroadcasterID = clip.ID.String(), testutil.StringPtr("12345")
		if err := clipRepo.Create(ctx, clip); err != nil {
			t.Fatalf("create clip: %v", err)
		}
	}
	for _, statement := range []struct {
		query string
		args  []any
	}{
		{"UPDATE clips SET submitted_by_user_id = $2 WHERE id = $1", []any{hidden.ID, blocked.ID}},
		{"INSERT INTO broadcaster_follows (user_id, broadcaster_id, broadcaster_name) VALUES ($1, '12345', 'broadcaster')", []any{viewer.ID}},
		{"INSERT INTO user_blocks (user_id, blocked_user_id) VALUES ($1, $2)", []any{viewer.ID, blocked.ID}},
		{"INSERT INTO categories (id, name, slug, category_type, is_public) VALUES ($1, 'Fixture', 'fixture', 'topic', true)", []any{topicID}},
		{"INSERT INTO clip_topics (clip_id, topic_id, source, confidence) VALUES ($1, $2, 'manual', 1)", []any{automated.ID, topicID}},
		{"INSERT INTO votes (user_id, clip_id, vote_type) VALUES ($1, $2, 1)", []any{viewer.ID, automated.ID}},
		{"INSERT INTO favorites (user_id, clip_id) VALUES ($1, $2)", []any{viewer.ID, automated.ID}},
		{"INSERT INTO watch_history (user_id, clip_id, progress_seconds, duration_seconds) VALUES ($1, $2, 15, 30)", []any{viewer.ID, automated.ID}},
	} {
		if _, err := pool.Exec(ctx, statement.query, statement.args...); err != nil {
			t.Fatalf("%s: %v", statement.query, err)
		}
	}

	router := gin.New()
	router.Use(func(c *gin.Context) {
		if c.GetHeader("X-Viewer") != "" {
			c.Set("user_id", viewer.ID)
		}
	})
	feeds := NewFeedHandler(services.NewFeedService(nil, clipRepo, userRepo, nil), nil, nil, nil, nil)
	router.GET("/feeds/following", feeds.GetFollowingFeed)
	router.GET("/feeds/clips", feeds.GetFilteredClips)
	router.GET("/categories/:slug/clips", NewCategoryHandler(repository.NewCategoryRepository(pool), clipRepo).ListCategoryClips)

	type reaction struct {
		ID          uuid.UUID                 `json:"id"`
		UserVote    *int                      `json:"user_vote"`
		IsFavorited bool                      `json:"is_favorited"`
		UpvoteCount int                       `json:"upvote_count"`
		Watched     *models.WatchProgressInfo `json:"watch_progress"`
	}
	for _, test := range []struct {
		path     string
		signedIn bool
		count    int
	}{{"/feeds/following", true, 1}, {"/feeds/clips?sort=new", true, 2}, {"/categories/fixture/clips", true, 1}, {"/categories/fixture/clips", false, 1}} {
		request := httptest.NewRequest(http.MethodGet, test.path, nil)
		if test.signedIn {
			request.Header.Set("X-Viewer", "1")
		}
		response := httptest.NewRecorder()
		router.ServeHTTP(response, request)
		var payload struct{ Data, Clips []reaction }
		if err := json.Unmarshal(response.Body.Bytes(), &payload); err != nil {
			t.Fatalf("%s: decode %q: %v", test.path, response.Body.String(), err)
		}
		clips := append(payload.Data, payload.Clips...)
		if len(clips) != test.count || clips[0].ID != automated.ID {
			t.Fatalf("%s: clips = %+v, want %d, the first %s", test.path, clips, test.count, automated.ID)
		}
		voted := clips[0].UserVote != nil && *clips[0].UserVote == 1
		watched := clips[0].Watched != nil && clips[0].Watched.ProgressPercent == 50
		if voted != test.signedIn || clips[0].IsFavorited != test.signedIn || watched != test.signedIn || clips[0].UpvoteCount != 1 {
			t.Fatalf("%s signed in %t: reactions = %+v", test.path, test.signedIn, clips[0])
		}
	}
}
