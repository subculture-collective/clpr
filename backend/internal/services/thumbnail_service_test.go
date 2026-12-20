package services

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
	"time"

	"git.subcult.tv/subculture-collective/clpr/internal/models"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

func newTestThumbnailService(ffmpegPath, outputDir, apiKey, apiURL, model string, enabled bool) *ThumbnailService {
	return NewThumbnailService(ffmpegPath, outputDir, "openai", apiKey, apiURL, model, "", "", enabled, 30)
}

const testThumbnailDataURL = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="

func TestContentTagCatalogIsLargeUniqueAndPrompted(t *testing.T) {
	assert.GreaterOrEqual(t, len(contentTagCatalog), 100, "the expanded catalog should cover substantially more than the legacy ten tags")
	assert.Len(t, contentTagSlugs, len(contentTagCatalog))

	validSlug := regexp.MustCompile(`^[a-z0-9]+(?:-[a-z0-9]+)*$`)
	seen := make(map[string]bool, len(contentTagCatalog))
	prompt := contentTagPromptCatalog()
	for _, tag := range contentTagCatalog {
		assert.True(t, validSlug.MatchString(tag.Slug), "invalid content tag slug %q", tag.Slug)
		assert.False(t, seen[tag.Slug], "duplicate content tag slug %q", tag.Slug)
		seen[tag.Slug] = true
		assert.NotEmpty(t, tag.Name)
		assert.NotEmpty(t, tag.Description)
		assert.Contains(t, []contentTagEvidence{visibleTag, contextualTag, strongTag}, tag.Evidence)
		assert.Equal(t, 1, strings.Count(prompt, "- "+tag.Slug+":"), "catalog tag should appear exactly once in the model prompt")
	}

	assert.True(t, seen["gameplay"])
	assert.True(t, seen["conversation"])
	assert.True(t, seen["music-performance"])
	assert.True(t, seen["boss-fight"])
	assert.True(t, seen["close-call"])
	assert.True(t, seen["cosplay"])
}

func TestFilterContentTagsBoundsExpandedModelOutput(t *testing.T) {
	tags := filterContentTags([]string{
		"gameplay", "conversation", "music-performance", "boss-fight", "close-call",
		"cosplay", "unknown", "gameplay",
	})
	assert.Equal(t, []string{"gameplay", "conversation", "music-performance", "boss-fight", "close-call"}, tags)
}

func TestNewThumbnailService(t *testing.T) {
	svc := NewThumbnailService(
		"ffmpeg",
		"/tmp/thumbs",
		"openai",
		"test-api-key",
		"https://api.openai.com/v1/chat/completions",
		"gpt-4o-mini",
		"", "",
		true,
		30,
	)

	assert.NotNil(t, svc)
	assert.True(t, svc.enabled)
	assert.True(t, svc.Operational())
	assert.Equal(t, "ffmpeg", svc.ffmpegPath)
	assert.Equal(t, "/tmp/thumbs", svc.outputDir)
}

func TestThumbnailService_Operational_Disabled(t *testing.T) {
	svc := newTestThumbnailService(
		"ffmpeg",
		"/tmp/thumbs",
		"", // no API key
		"", // no API URL
		"",
		false,
	)

	assert.False(t, svc.Operational())
	assert.False(t, svc.Enabled())
}

func TestExtractThumbnails_SkipsWithoutFfmpeg(t *testing.T) {
	if _, err := exec.LookPath("ffmpeg"); err != nil {
		t.Skip("ffmpeg not available in PATH")
	}

	// Create a tiny test video with ffmpeg so we have something to extract from.
	tmpDir := t.TempDir()
	videoPath := filepath.Join(tmpDir, "test.mp4")

	// Generate a 2-second test video with a solid color.
	genCmd := exec.Command("ffmpeg",
		"-f", "lavfi",
		"-i", "color=c=red:s=128x72:d=2",
		"-c:v", "libx264",
		"-preset", "ultrafast",
		"-y", videoPath,
	)
	out, err := genCmd.CombinedOutput()
	require.NoError(t, err, "ffmpeg gen failed: %s", string(out))

	outputDir := filepath.Join(tmpDir, "thumbs")
	require.NoError(t, os.MkdirAll(outputDir, 0755))

	svc := newTestThumbnailService("ffmpeg", outputDir, "", "", "", false)
	ctx := context.Background()

	thumbs, err := svc.ExtractThumbnails(ctx, videoPath, 2.0)
	require.NoError(t, err)
	assert.Len(t, thumbs, 3)

	for i, p := range thumbs {
		assert.True(t, strings.HasSuffix(p, ".jpg"), "thumbnail %d should be .jpg: %s", i, p)
		info, err := os.Stat(p)
		require.NoError(t, err, "thumbnail %d should exist: %s", i, p)
		assert.Greater(t, info.Size(), int64(0), "thumbnail %d should be non-empty", i)
	}
}

func TestClassifyThumbnails_Disabled(t *testing.T) {
	svc := newTestThumbnailService("ffmpeg", "/tmp", "", "", "", false)

	ctx := context.Background()
	tags, err := svc.ClassifyThumbnails(ctx, []string{"/fake/path.jpg"}, "Test Game")
	require.ErrorIs(t, err, ErrVisionAPIUnavailable)
	assert.Nil(t, tags)
}

func TestClassifyThumbnails_WithMockAPI(t *testing.T) {
	// Create a small test JPEG to embed.
	tmpDir := t.TempDir()
	imgPath := filepath.Join(tmpDir, "test.jpg")
	require.NoError(t, os.WriteFile(imgPath, []byte("fake-jpeg-data"), 0644))

	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		assert.Equal(t, "POST", r.Method)
		assert.Contains(t, r.Header.Get("Authorization"), "Bearer test-api-key")
		assert.Equal(t, "application/json", r.Header.Get("Content-Type"))

		// Return a valid vision API response.
		resp := map[string]interface{}{
			"choices": []map[string]interface{}{
				{
					"message": map[string]string{
						"content": `{"tags": ["clutch", "highlights"]}`,
					},
				},
			},
		}
		w.Header().Set("Content-Type", "application/json")
		json.NewEncoder(w).Encode(resp)
	}))
	defer server.Close()

	svc := newTestThumbnailService("ffmpeg", tmpDir, "test-api-key", server.URL, "gpt-4o-mini", true)
	ctx := context.Background()

	tags, err := svc.ClassifyThumbnails(ctx, []string{imgPath}, "Valorant")
	require.NoError(t, err)
	assert.Equal(t, []string{"clutch", "highlights"}, tags)
}

func TestAnalyzeClipThumbnail_PausesProviderAfterPaymentFailure(t *testing.T) {
	thumbnailURL := testThumbnailDataURL
	requests := 0
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		requests++
		http.Error(w, `{"error":"insufficient credits"}`, http.StatusPaymentRequired)
	}))
	defer server.Close()

	svc := newTestThumbnailService("ffmpeg", t.TempDir(), "test-api-key", server.URL, "vision-model", true)
	clip := &models.Clip{Title: "clip", ThumbnailURL: &thumbnailURL}

	_, err := svc.AnalyzeClipThumbnail(context.Background(), clip)
	require.Error(t, err)
	assert.Contains(t, err.Error(), "status 402")
	assert.False(t, svc.Operational())

	_, err = svc.AnalyzeClipThumbnail(context.Background(), clip)
	require.ErrorIs(t, err, ErrVisionProviderPaused)
	assert.Equal(t, 1, requests, "a paused provider must not receive another queued request")
}

func TestAnalyzeClipThumbnail_DefersProviderAfterTransientOutage(t *testing.T) {
	thumbnailURL := testThumbnailDataURL
	requests := 0
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		requests++
		w.Header().Set("Retry-After", "60")
		http.Error(w, `{"error":"temporarily unavailable"}`, http.StatusServiceUnavailable)
	}))
	defer server.Close()

	svc := newTestThumbnailService("ffmpeg", t.TempDir(), "test-api-key", server.URL, "vision-model", true)
	clip := &models.Clip{Title: "clip", ThumbnailURL: &thumbnailURL}

	_, err := svc.AnalyzeClipThumbnail(context.Background(), clip)
	require.Error(t, err)
	assert.Contains(t, err.Error(), "status 503")
	assert.False(t, svc.Operational())

	_, err = svc.AnalyzeClipThumbnail(context.Background(), clip)
	require.ErrorIs(t, err, ErrVisionProviderPaused)
	assert.Equal(t, 1, requests, "a transient outage must defer the remaining queue")

	svc.pauseMu.Lock()
	svc.pause.until = time.Now().Add(-time.Second)
	svc.pauseMu.Unlock()
	assert.True(t, svc.Operational(), "an expired transient pause must reopen automatically")
}

func TestAnalyzeClipThumbnail_RepeatAbortDoesNotPauseProvider(t *testing.T) {
	thumbnailURL := testThumbnailDataURL
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		http.Error(w, `{"error":{"message":"prediction aborted, token repeat limit reached","type":"api_error"}}`, http.StatusInternalServerError)
	}))
	defer server.Close()

	svc := newTestThumbnailService("ffmpeg", t.TempDir(), "test-api-key", server.URL, "vision-model", true)
	clip := &models.Clip{Title: "clip", ThumbnailURL: &thumbnailURL}

	_, err := svc.AnalyzeClipThumbnail(context.Background(), clip)
	require.Error(t, err)
	assert.Contains(t, err.Error(), "status 500")
	assert.True(t, svc.Operational(), "one looping clip must not pause tagging for the rest of the queue")
}

func TestThumbnailDataURLRejectsNonTwitchRemoteHost(t *testing.T) {
	svc := newTestThumbnailService("ffmpeg", t.TempDir(), "test-api-key", "https://vision.invalid", "vision-model", true)
	_, err := svc.fetchThumbnailDataURL(context.Background(), "https://example.com/image.jpg")
	require.Error(t, err)
	assert.Contains(t, err.Error(), "allowed Twitch CDN")
}

func TestAnalyzeClipThumbnail_UsesTwitchThumbnailAndMetadata(t *testing.T) {
	thumbnailURL := testThumbnailDataURL
	gameName := "VALORANT"
	language := "en"
	duration := 31.2

	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var body map[string]interface{}
		require.NoError(t, json.NewDecoder(r.Body).Decode(&body))
		encoded, err := json.Marshal(body)
		require.NoError(t, err)
		requestText := string(encoded)

		assert.Contains(t, requestText, "data:image/png;base64,")
		assert.Contains(t, requestText, "ranked demon gets humbled")
		assert.Contains(t, requestText, "StreamerOne")
		assert.Contains(t, requestText, "ClipperTwo")
		assert.Contains(t, requestText, gameName)
		assert.Contains(t, requestText, language)
		assert.Contains(t, requestText, `\"confidence\":0.0`)
		assert.Contains(t, requestText, `\"evidence\":[\"short string\"]`)
		assert.Contains(t, requestText, "confidence must be a JSON number")
		assert.Contains(t, requestText, `use basis \"insufficient\"`)
		assert.Contains(t, requestText, "Evaluate tags independently")
		assert.Contains(t, requestText, "return empty tags only when none are supported")

		resp := map[string]interface{}{
			"choices": []map[string]interface{}{
				{"message": map[string]string{"content": `{
					"suggested_title":"Ranked Demon Gets Humbled",
					"confidence":0.94,
					"basis":"source_title",
					"evidence":["The source title already identifies the moment."],
					"tags":["funny","unknown_tag"]
				}`}},
			},
		}
		w.Header().Set("Content-Type", "application/json")
		require.NoError(t, json.NewEncoder(w).Encode(resp))
	}))
	defer server.Close()

	svc := newTestThumbnailService("ffmpeg", t.TempDir(), "test-api-key", server.URL, "gpt-4o-mini", true)
	result, err := svc.AnalyzeClipThumbnail(context.Background(), &models.Clip{
		Title:           "ranked demon gets humbled",
		BroadcasterName: "StreamerOne",
		CreatorName:     "ClipperTwo",
		GameName:        &gameName,
		Language:        &language,
		Duration:        &duration,
		ThumbnailURL:    &thumbnailURL,
	})

	require.NoError(t, err)
	assert.Equal(t, "Ranked Demon Gets Humbled", result.SuggestedTitle)
	assert.Equal(t, 0.94, result.Confidence)
	assert.Equal(t, "source_title", result.Basis)
	assert.Equal(t, []string{"The source title already identifies the moment."}, result.Evidence)
	assert.Equal(t, []string{"funny"}, result.Tags)
}

func TestAnalyzeClipThumbnail_DowngradesTranscriptBasisWithoutTranscript(t *testing.T) {
	thumbnailURL := testThumbnailDataURL
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		resp := map[string]interface{}{
			"choices": []map[string]interface{}{
				{"message": map[string]string{"content": `{
					"suggested_title":"An Invented Outcome",
					"confidence":0.99,
					"basis":"transcript",
					"evidence":[],
					"tags":[]
				}`}},
			},
		}
		require.NoError(t, json.NewEncoder(w).Encode(resp))
	}))
	defer server.Close()

	svc := newTestThumbnailService("ffmpeg", t.TempDir(), "test-api-key", server.URL, "gpt-4o-mini", true)
	clip := &models.Clip{Title: "clip", ThumbnailURL: &thumbnailURL}
	result, err := svc.AnalyzeClipThumbnail(context.Background(), clip)

	require.NoError(t, err)
	assert.Equal(t, "insufficient", result.Basis)
	assert.Zero(t, result.Confidence)
	assert.False(t, ShouldApplySuggestedTitle(clip, result))
}

func TestAnalyzeClipThumbnail_TreatsCopiedBasisListAsInsufficient(t *testing.T) {
	thumbnailURL := testThumbnailDataURL
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var body map[string]interface{}
		require.NoError(t, json.NewDecoder(r.Body).Decode(&body))
		encoded, err := json.Marshal(body)
		require.NoError(t, err)
		assert.Contains(t, string(encoded), `\"basis\":\"source_title|visible|metadata|insufficient\"`)
		require.NoError(t, json.NewEncoder(w).Encode(map[string]interface{}{
			"choices": []map[string]interface{}{
				{"message": map[string]string{"content": `{
					"suggested_title":"Player Clutches A Round",
					"confidence":0.95,
					"basis":"source_title|transcript|visible",
					"evidence":["A scoreboard is visible."],
					"tags":["highlights"]
				}`}},
			},
		}))
	}))
	defer server.Close()

	svc := newTestThumbnailService("ffmpeg", t.TempDir(), "test-api-key", server.URL, "gpt-4o-mini", true)
	clip := &models.Clip{Title: "clip", ThumbnailURL: &thumbnailURL}
	result, err := svc.AnalyzeClipThumbnail(context.Background(), clip)

	require.NoError(t, err)
	assert.Equal(t, "insufficient", result.Basis)
	assert.Zero(t, result.Confidence)
	assert.Equal(t, []string{"highlights"}, result.Tags)
	assert.False(t, ShouldApplySuggestedTitle(clip, result))
}

func TestAnalyzeClipWithTranscriptUsesSpokenWordsAsTitleEvidence(t *testing.T) {
	thumbnailURL := testThumbnailDataURL
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var body map[string]interface{}
		require.NoError(t, json.NewDecoder(r.Body).Decode(&body))
		encoded, err := json.Marshal(body)
		require.NoError(t, err)
		assert.Contains(t, string(encoded), "I cannot believe that final save")

		require.NoError(t, json.NewEncoder(w).Encode(map[string]interface{}{
			"choices": []map[string]interface{}{
				{"message": map[string]string{"content": `{
					"suggested_title":"cannot believe that final save",
					"confidence":0.97,
					"basis":"transcript",
					"evidence":["The speaker reacts to a final save."],
					"tags":["reaction","highlights"]
				}`}},
			},
		}))
	}))
	defer server.Close()

	svc := newTestThumbnailService("ffmpeg", t.TempDir(), "test-api-key", server.URL, "gpt-4o-mini", true)
	result, err := svc.AnalyzeClipWithTranscript(context.Background(), &models.Clip{
		Title: "clip", ThumbnailURL: &thumbnailURL,
	}, "I cannot believe that final save")

	require.NoError(t, err)
	assert.Equal(t, "transcript", result.Basis)
	assert.True(t, ShouldApplySuggestedTitle(&models.Clip{Title: "clip"}, result))
}

func TestShouldApplySuggestedTitle_PreservesInformativeTwitchTitle(t *testing.T) {
	clip := &models.Clip{Title: "Ranked demon gets humbled on the final round"}
	result := &ClipThumbnailEnrichment{
		SuggestedTitle: "Streamer Wins the Final Round",
		Confidence:     0.99,
		Basis:          "visible",
	}

	assert.False(t, ShouldApplySuggestedTitle(clip, result))
}

func TestShouldApplySuggestedTitle_RepairsWeakAutomatedTitle(t *testing.T) {
	clip := &models.Clip{Title: "lol"}
	result := &ClipThumbnailEnrichment{
		SuggestedTitle: "a surprised reaction on stream",
		Confidence:     0.94,
		Basis:          "visible",
	}

	assert.True(t, ShouldApplySuggestedTitle(clip, result))
}

func TestShouldApplySuggestedTitle_RejectsInsufficientOrUncertainSuggestion(t *testing.T) {
	clip := &models.Clip{Title: "clip"}

	assert.False(t, ShouldApplySuggestedTitle(clip, &ClipThumbnailEnrichment{
		SuggestedTitle: "An Exciting Moment on Stream",
		Confidence:     0.99,
		Basis:          "insufficient",
	}))
	assert.False(t, ShouldApplySuggestedTitle(clip, &ClipThumbnailEnrichment{
		SuggestedTitle: "An Exciting Moment on Stream",
		Confidence:     0.89,
		Basis:          "visible",
	}))
}

func TestShouldApplySuggestedTitle_RejectsSourceTitleBasisForWeakTitle(t *testing.T) {
	assert.False(t, ShouldApplySuggestedTitle(&models.Clip{Title: "cba"}, &ClipThumbnailEnrichment{
		SuggestedTitle: "Gonzoop - Just Resubscribed!",
		Confidence:     0.95,
		Basis:          "source_title",
	}))
}

func TestShouldApplySuggestedTitle_NeverChangesUserSubmittedClip(t *testing.T) {
	userID := uuid.New()
	clip := &models.Clip{Title: "lol", SubmittedByUserID: &userID}
	result := &ClipThumbnailEnrichment{
		SuggestedTitle: "A Surprised Reaction on Stream",
		Confidence:     0.99,
		Basis:          "visible",
	}

	assert.False(t, ShouldApplySuggestedTitle(clip, result))
}

func TestClassifyThumbnails_WithMockAPI_SingleTag(t *testing.T) {
	tmpDir := t.TempDir()
	imgPath := filepath.Join(tmpDir, "test.jpg")
	require.NoError(t, os.WriteFile(imgPath, []byte("fake-data"), 0644))

	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		resp := map[string]interface{}{
			"choices": []map[string]interface{}{
				{
					"message": map[string]string{
						"content": `{"tags": ["funny"]}`,
					},
				},
			},
		}
		w.Header().Set("Content-Type", "application/json")
		json.NewEncoder(w).Encode(resp)
	}))
	defer server.Close()

	svc := newTestThumbnailService("ffmpeg", tmpDir, "test-api-key", server.URL, "gpt-4o-mini", true)
	ctx := context.Background()

	tags, err := svc.ClassifyThumbnails(ctx, []string{imgPath}, "Minecraft")
	require.NoError(t, err)
	assert.Equal(t, []string{"funny"}, tags)
}

func TestClassifyThumbnails_WithMockAPI_FiltersUnknownTags(t *testing.T) {
	tmpDir := t.TempDir()
	imgPath := filepath.Join(tmpDir, "test.jpg")
	require.NoError(t, os.WriteFile(imgPath, []byte("fake-data"), 0644))

	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		// Return a mix of valid and unknown tags.
		resp := map[string]interface{}{
			"choices": []map[string]interface{}{
				{
					"message": map[string]string{
						"content": `{"tags": ["clutch", "unknown_tag", "fail"]}`,
					},
				},
			},
		}
		w.Header().Set("Content-Type", "application/json")
		json.NewEncoder(w).Encode(resp)
	}))
	defer server.Close()

	svc := newTestThumbnailService("ffmpeg", tmpDir, "test-api-key", server.URL, "gpt-4o-mini", true)
	ctx := context.Background()

	tags, err := svc.ClassifyThumbnails(ctx, []string{imgPath}, "League of Legends")
	require.NoError(t, err)
	assert.Equal(t, []string{"clutch", "fail"}, tags)
}

func TestClassifyThumbnails_WithMockAPI_Deduplicates(t *testing.T) {
	tmpDir := t.TempDir()
	imgPath := filepath.Join(tmpDir, "test.jpg")
	require.NoError(t, os.WriteFile(imgPath, []byte("fake-data"), 0644))

	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		resp := map[string]interface{}{
			"choices": []map[string]interface{}{
				{
					"message": map[string]string{
						"content": `{"tags": ["clutch", "clutch", "funny"]}`,
					},
				},
			},
		}
		w.Header().Set("Content-Type", "application/json")
		json.NewEncoder(w).Encode(resp)
	}))
	defer server.Close()

	svc := newTestThumbnailService("ffmpeg", tmpDir, "test-api-key", server.URL, "gpt-4o-mini", true)
	ctx := context.Background()

	tags, err := svc.ClassifyThumbnails(ctx, []string{imgPath}, "Valorant")
	require.NoError(t, err)
	assert.Equal(t, []string{"clutch", "funny"}, tags)
}

func TestClassifyThumbnails_WithMockAPI_Error(t *testing.T) {
	tmpDir := t.TempDir()
	imgPath := filepath.Join(tmpDir, "test.jpg")
	require.NoError(t, os.WriteFile(imgPath, []byte("fake-data"), 0644))

	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusInternalServerError)
		w.Write([]byte("Internal server error"))
	}))
	defer server.Close()

	svc := newTestThumbnailService("ffmpeg", tmpDir, "test-api-key", server.URL, "gpt-4o-mini", true)
	ctx := context.Background()

	tags, err := svc.ClassifyThumbnails(ctx, []string{imgPath}, "Game")
	assert.Error(t, err)
	assert.Nil(t, tags)
	assert.Contains(t, err.Error(), "500")
}

func TestClassifyThumbnails_WithMockAPI_MalformedResponse(t *testing.T) {
	tmpDir := t.TempDir()
	imgPath := filepath.Join(tmpDir, "test.jpg")
	require.NoError(t, os.WriteFile(imgPath, []byte("fake-data"), 0644))

	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		// Return invalid JSON in the message content.
		resp := map[string]interface{}{
			"choices": []map[string]interface{}{
				{
					"message": map[string]string{
						"content": "not json at all",
					},
				},
			},
		}
		w.Header().Set("Content-Type", "application/json")
		json.NewEncoder(w).Encode(resp)
	}))
	defer server.Close()

	svc := newTestThumbnailService("ffmpeg", tmpDir, "test-api-key", server.URL, "gpt-4o-mini", true)
	ctx := context.Background()

	tags, err := svc.ClassifyThumbnails(ctx, []string{imgPath}, "Game")
	assert.Error(t, err)
	assert.Nil(t, tags)
}

// TestClassifyThumbnails_WithMockAPI_OpenRouterHeaders verifies that the
// HTTP-Referer and X-Title headers are sent when provider is "openrouter".
func TestClassifyThumbnails_WithMockAPI_OpenRouterHeaders(t *testing.T) {
	tmpDir := t.TempDir()
	imgPath := filepath.Join(tmpDir, "test.jpg")
	require.NoError(t, os.WriteFile(imgPath, []byte("fake-data"), 0644))

	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		assert.Equal(t, "openrouter.ai", r.Header.Get("HTTP-Referer"))
		assert.Equal(t, "TestApp", r.Header.Get("X-Title"))
		assert.Contains(t, r.Header.Get("Authorization"), "Bearer or-key")

		resp := map[string]interface{}{
			"choices": []map[string]interface{}{
				{"message": map[string]string{"content": `{"tags": ["irl"]}`}},
			},
		}
		w.Header().Set("Content-Type", "application/json")
		json.NewEncoder(w).Encode(resp)
	}))
	defer server.Close()

	svc := NewThumbnailService("ffmpeg", tmpDir, "openrouter", "or-key", server.URL,
		"openai/gpt-4o-mini", "openrouter.ai", "TestApp", true, 30)
	ctx := context.Background()

	tags, err := svc.ClassifyThumbnails(ctx, []string{imgPath}, "Just Chatting")
	require.NoError(t, err)
	assert.Equal(t, []string{"irl"}, tags)
}

// TestClassifyThumbnails_WithRealAPI performs a live API call through the same
// OpenAI-compatible request and parser used by the worker. It is skipped unless
// VISION_API_KEY and VISION_API_URL are set explicitly.
func TestClassifyThumbnails_WithRealAPI(t *testing.T) {
	apiKey := os.Getenv("VISION_API_KEY")
	apiURL := os.Getenv("VISION_API_URL")
	if apiKey == "" || apiURL == "" {
		t.Skip("Skipping real vision API test: set VISION_API_KEY and VISION_API_URL to run")
	}

	model := os.Getenv("VISION_MODEL")
	if model == "" {
		model = "gpt-4o-mini"
	}

	tmpDir := t.TempDir()

	// Create a valid one-pixel PNG. The model may reasonably abstain on it, but
	// the request, image input, structured response, and parser must all work.
	imgPath := filepath.Join(tmpDir, "test_frame.png")
	imageBytes, err := base64.StdEncoding.DecodeString(strings.TrimPrefix(testThumbnailDataURL, "data:image/png;base64,"))
	require.NoError(t, err)
	require.NoError(t, os.WriteFile(imgPath, imageBytes, 0644))

	svc := newTestThumbnailService("ffmpeg", tmpDir, apiKey, apiURL, model, true)
	require.True(t, svc.Operational())

	ctx := context.Background()
	tags, err := svc.ClassifyThumbnails(ctx, []string{imgPath}, "Unknown Game")
	require.NoError(t, err)

	t.Logf("Real API returned tags: %v", tags)

	// All returned tags should be valid content slugs.
	validSet := map[string]bool{}
	for _, s := range contentTagSlugs {
		validSet[s] = true
	}
	for _, tag := range tags {
		assert.True(t, validSet[tag], "tag %q is not a valid content tag slug", tag)
	}
}

// TestExtractThumbnails_InvalidVideo ensures ffmpeg errors propagate cleanly.
func TestExtractThumbnails_InvalidVideo(t *testing.T) {
	if _, err := exec.LookPath("ffmpeg"); err != nil {
		t.Skip("ffmpeg not available in PATH")
	}

	tmpDir := t.TempDir()
	outputDir := filepath.Join(tmpDir, "thumbs")
	require.NoError(t, os.MkdirAll(outputDir, 0755))

	// Non-video file as input.
	badPath := filepath.Join(tmpDir, "notavideo.mp4")
	require.NoError(t, os.WriteFile(badPath, []byte("this is not a video"), 0644))

	svc := newTestThumbnailService("ffmpeg", outputDir, "", "", "", false)
	ctx := context.Background()

	_, err := svc.ExtractThumbnails(ctx, badPath, 10.0)
	assert.Error(t, err)
	assert.Contains(t, err.Error(), "extracting thumbnail")
}

func TestShouldApplySuggestedTitle_RejectsNamesNotInTheMetadata(t *testing.T) {
	game := "Family Feud"
	clip := &models.Clip{Title: "rdj", BroadcasterName: "KaiCenat", CreatorName: "kaitae24", GameName: &game}
	for title, want := range map[string]bool{
		"Ninja's Christmas Stream":           false,
		"streamer plays Valorant":            false,
		"KaiCenat plays Family Feud":         true,
		"Kai Cenat by a decorated fireplace": true,
		"two people in front of a tree":      true,
	} {
		got := ShouldApplySuggestedTitle(clip, &ClipThumbnailEnrichment{SuggestedTitle: title, Confidence: 0.95, Basis: "visible"})
		assert.Equal(t, want, got, title)
	}
	assert.Equal(t, "Two people in front of a tree", CapitalizeTitle(clip, "two people in front of a tree"))
	assert.Equal(t, "caseoh_ plays a quiz", CapitalizeTitle(&models.Clip{BroadcasterName: "caseoh_"}, "caseoh_ plays a quiz"))
}
