package services

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"image"
	"image/jpeg"
	"net/http"
	"net/http/httptest"
	"testing"

	"git.subcult.tv/subculture-collective/clpr/internal/models"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

type visibleTagRequest struct {
	Store  *bool                  `json:"store"`
	State  map[string]interface{} `json:"state"`
	Images []struct {
		MediaType string `json:"mediaType"`
		Base64    string `json:"base64"`
	} `json:"images"`
	Questions map[string]struct {
		Type string `json:"type"`
	} `json:"questions"`
}

func jpegThumbnailDataURL(t *testing.T) string {
	t.Helper()
	var buf bytes.Buffer
	require.NoError(t, jpeg.Encode(&buf, image.NewRGBA(image.Rect(0, 0, 480, 272)), nil))
	return "data:image/jpeg;base64," + base64.StdEncoding.EncodeToString(buf.Bytes())
}

// newTaggedThumbnailService returns a service whose visible tags come from
// snap and whose titles come from vision.
func newTaggedThumbnailService(t *testing.T, snap, vision http.HandlerFunc) *ThumbnailService {
	t.Helper()
	snapServer := httptest.NewServer(snap)
	t.Cleanup(snapServer.Close)
	visionServer := httptest.NewServer(vision)
	t.Cleanup(visionServer.Close)
	svc := newTestThumbnailService("ffmpeg", t.TempDir(), "key", visionServer.URL, "model", true)
	tagger := NewVisibleTagger("snap-key")
	tagger.url = snapServer.URL
	svc.SetVisibleTagger(tagger)
	return svc
}

func answerVisibleTags(t *testing.T, w http.ResponseWriter, request visibleTagRequest, likely map[string]float64) {
	t.Helper()
	answers := map[string]map[string]float64{}
	for slug := range request.Questions {
		answers[slug] = map[string]float64{"noul": likely[slug]}
	}
	require.NoError(t, json.NewEncoder(w).Encode(map[string]interface{}{"answers": answers}))
}

func unexpectedVisionCall(t *testing.T) http.HandlerFunc {
	return func(http.ResponseWriter, *http.Request) {
		t.Error("the vision model must not run for an informative title without a transcript")
	}
}

func testTaggedClip(t *testing.T, title string) *models.Clip {
	thumbnail, game := jpegThumbnailDataURL(t), "Rocket League"
	return &models.Clip{ID: uuid.New(), Title: title, GameName: &game, ThumbnailURL: &thumbnail}
}

func TestNewVisibleTagger_NeedsKey(t *testing.T) {
	assert.Nil(t, NewVisibleTagger(" "))
}

func TestVisibleTagger_TagsClipWithoutVisionModel(t *testing.T) {
	var request visibleTagRequest
	svc := newTaggedThumbnailService(t, func(w http.ResponseWriter, r *http.Request) {
		assert.Equal(t, "Bearer snap-key", r.Header.Get("Authorization"))
		require.NoError(t, json.NewDecoder(r.Body).Decode(&request))
		answerVisibleTags(t, w, request, map[string]float64{"gameplay": 0.81, "facecam": 0.97, "vtuber": 0.79})
	}, unexpectedVisionCall(t))

	clip := testTaggedClip(t, "Ceiling shot to win the series")
	result, err := svc.AnalyzeClipThumbnail(context.Background(), clip)
	require.NoError(t, err)
	assert.Equal(t, []string{"facecam", "gameplay"}, result.Tags)
	assert.False(t, ShouldApplySuggestedTitle(clip, result))
	assert.Equal(t, clip.Title, result.SuggestedTitle)

	require.NotNil(t, request.Store)
	assert.False(t, *request.Store)
	assert.Equal(t, "Rocket League", request.State["twitch_category"])
	for _, tag := range contentTagCatalog {
		_, asked := request.Questions[tag.Slug]
		assert.Equal(t, tag.Evidence == visibleTag, asked, tag.Slug)
	}
	require.Len(t, request.Images, 1)
	data, err := base64.StdEncoding.DecodeString(request.Images[0].Base64)
	require.NoError(t, err)
	config, err := jpeg.DecodeConfig(bytes.NewReader(data))
	require.NoError(t, err)
	assert.Equal(t, 960, config.Width)
	assert.Equal(t, 544, config.Height)
}

func TestVisibleTagger_WeakTitleStillUsesVisionModel(t *testing.T) {
	svc := newTaggedThumbnailService(t, func(w http.ResponseWriter, r *http.Request) {
		var request visibleTagRequest
		require.NoError(t, json.NewDecoder(r.Body).Decode(&request))
		answerVisibleTags(t, w, request, map[string]float64{"gameplay": 0.99})
	}, func(w http.ResponseWriter, _ *http.Request) {
		content := `{"suggested_title":"Rocket League overtime goal","confidence":0.95,"basis":"visible","evidence":["scoreboard"],"tags":["facecam","tutorial"]}`
		require.NoError(t, json.NewEncoder(w).Encode(map[string]interface{}{
			"choices": []map[string]interface{}{{"message": map[string]string{"content": content}}},
		}))
	})
	clip := testTaggedClip(t, "lol")
	result, err := svc.AnalyzeClipThumbnail(context.Background(), clip)
	require.NoError(t, err)
	assert.True(t, ShouldApplySuggestedTitle(clip, result))
	assert.Equal(t, []string{"gameplay", "tutorial"}, result.Tags, "only Snap may add visible tags")
}

func TestVisibleTagger_KeepsTagsWhenVisionModelIsDown(t *testing.T) {
	svc := newTaggedThumbnailService(t, func(w http.ResponseWriter, r *http.Request) {
		var request visibleTagRequest
		require.NoError(t, json.NewDecoder(r.Body).Decode(&request))
		answerVisibleTags(t, w, request, map[string]float64{"gameplay": 0.99})
	}, func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(http.StatusBadGateway)
	})
	for range 2 {
		clip := testTaggedClip(t, "lol")
		result, err := svc.AnalyzeClipThumbnail(context.Background(), clip)
		require.NoError(t, err)
		assert.Equal(t, []string{"gameplay"}, result.Tags)
		assert.False(t, ShouldApplySuggestedTitle(clip, result))
	}
	assert.True(t, svc.Operational(), "a paused title model must not stop tagging")
}

func TestVisibleTagger_PausesOnlyForProviderFailures(t *testing.T) {
	for status, paused := range map[int]bool{
		http.StatusUnauthorized:        true,
		http.StatusPaymentRequired:     true,
		http.StatusTooManyRequests:     true,
		http.StatusServiceUnavailable:  true,
		http.StatusBadRequest:          false,
		http.StatusUnprocessableEntity: false,
	} {
		svc := newTaggedThumbnailService(t, func(w http.ResponseWriter, _ *http.Request) {
			w.Header().Set("Retry-After", "60")
			w.WriteHeader(status)
		}, unexpectedVisionCall(t))
		_, err := svc.AnalyzeClipThumbnail(context.Background(), testTaggedClip(t, "Ceiling shot to win the series"))
		require.Error(t, err)
		assert.Equal(t, !paused, svc.Operational(), "status %d", status)
	}
}

func TestVisibleTagger_RejectsMissingAnswers(t *testing.T) {
	svc := newTaggedThumbnailService(t, func(w http.ResponseWriter, _ *http.Request) {
		_, _ = w.Write([]byte(`{"answers":{}}`))
	}, unexpectedVisionCall(t))
	_, err := svc.AnalyzeClipThumbnail(context.Background(), testTaggedClip(t, "Ceiling shot to win the series"))
	require.ErrorContains(t, err, "no answer")
}
