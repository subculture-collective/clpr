package services

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"image"
	"image/jpeg"
	_ "image/png" // Decode PNG thumbnails before enlarging them.
	"io"
	"net/http"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"

	"git.subcult.tv/subculture-collective/clpr/internal/models"
	"golang.org/x/image/draw"
)

const (
	visibleTaggerURL   = "https://api.subq.ai/v1/systemone"
	visibleTaggerModel = "subq-snap-1.3"
	// visibleTagCutoff is the lowest probability that attaches a tag. On 200
	// hand-labelled clips it gave 92% precision and 95% recall, and 91% and
	// 97% on 60 others.
	visibleTagCutoff = 0.8
)

// VisibleTagger asks a decision model one yes/no question per visible catalog
// tag about a clip's thumbnail. It sends the public thumbnail, title and
// category only, never a transcript.
type VisibleTagger struct {
	url        string
	apiKey     string
	httpClient *http.Client

	mu          sync.Mutex
	pausedUntil time.Time
	pauseReason error
}

// NewVisibleTagger returns nil without an API key, which leaves tagging to the
// configured vision model.
func NewVisibleTagger(apiKey string) *VisibleTagger {
	if strings.TrimSpace(apiKey) == "" {
		return nil
	}
	return &VisibleTagger{
		url:        visibleTaggerURL,
		apiKey:     apiKey,
		httpClient: &http.Client{Timeout: 30 * time.Second},
	}
}

type scoredTag struct {
	slug        string
	probability float64
}

func (t *VisibleTagger) availabilityError() error {
	t.mu.Lock()
	defer t.mu.Unlock()
	if time.Now().Before(t.pausedUntil) {
		return fmt.Errorf("%w: %v", ErrVisionProviderPaused, t.pauseReason)
	}
	return nil
}

// pause always expires: a rejected key or an ended free plan is retried rather
// than stopping tagging until the next restart.
func (t *VisibleTagger) pause(reason error, retryAfter time.Duration) {
	if retryAfter <= 0 {
		retryAfter = defaultVisionProviderBackoff
	}
	t.mu.Lock()
	defer t.mu.Unlock()
	t.pausedUntil = time.Now().Add(retryAfter)
	t.pauseReason = reason
}

// Tags returns the visible tags at or above the cutoff, most likely first.
func (t *VisibleTagger) Tags(ctx context.Context, clip *models.Clip, thumbnailDataURL string) ([]scoredTag, error) {
	if err := t.availabilityError(); err != nil {
		return nil, err
	}
	mediaType, encoded, err := enlargeThumbnail(thumbnailDataURL)
	if err != nil {
		return nil, err
	}
	questions := make(map[string]interface{})
	for _, tag := range contentTagCatalog {
		if tag.Evidence != visibleTag {
			continue
		}
		questions[tag.Slug] = map[string]string{
			"type": "noul",
			"instructions": fmt.Sprintf(
				"Does the attached thumbnail image itself show that the tag '%s' applies to this clip? The tag means: %s. The title and category are context only and are not proof.",
				tag.Name, tag.Description,
			),
		}
	}
	payload, err := json.Marshal(map[string]interface{}{
		"model":     visibleTaggerModel,
		"store":     false,
		"state":     map[string]interface{}{"title": clip.Title, "twitch_category": clip.GameName},
		"images":    []map[string]string{{"mediaType": mediaType, "base64": encoded}},
		"questions": questions,
	})
	if err != nil {
		return nil, fmt.Errorf("marshalling visible tag request: %w", err)
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, t.url, bytes.NewReader(payload))
	if err != nil {
		return nil, fmt.Errorf("creating visible tag request: %w", err)
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Authorization", "Bearer "+t.apiKey)
	req.Header.Set("User-Agent", "CLPR thumbnail tagging/1.0")
	resp, err := t.httpClient.Do(req)
	if err != nil {
		failure := fmt.Errorf("visible tag request failed: %w", err)
		if !errors.Is(ctx.Err(), context.Canceled) {
			t.pause(failure, 0)
		}
		return nil, failure
	}
	defer resp.Body.Close()
	body, err := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	if err != nil {
		return nil, fmt.Errorf("reading visible tag response: %w", err)
	}
	if resp.StatusCode != http.StatusOK {
		message := strings.TrimSpace(string(body))
		if len(message) > 300 {
			message = message[:300]
		}
		failure := fmt.Errorf("visible tag API returned status %d: %s", resp.StatusCode, message)
		switch resp.StatusCode {
		case http.StatusBadRequest, http.StatusRequestEntityTooLarge, http.StatusUnprocessableEntity:
			// This clip's input was refused; the provider still works.
		default:
			seconds, _ := strconv.Atoi(strings.TrimSpace(resp.Header.Get("Retry-After")))
			t.pause(failure, time.Duration(seconds)*time.Second)
		}
		return nil, failure
	}
	var parsed struct {
		Answers map[string]struct {
			Probability *float64 `json:"noul"`
		} `json:"answers"`
	}
	if err := json.Unmarshal(body, &parsed); err != nil {
		return nil, fmt.Errorf("parsing visible tag response: %w", err)
	}
	tags := make([]scoredTag, 0, 5)
	for slug := range questions {
		probability := parsed.Answers[slug].Probability
		if probability == nil {
			return nil, fmt.Errorf("visible tag response has no answer for %q", slug)
		}
		if *probability >= visibleTagCutoff {
			tags = append(tags, scoredTag{slug: slug, probability: *probability})
		}
	}
	sort.Slice(tags, func(i, j int) bool {
		if tags[i].probability != tags[j].probability {
			return tags[i].probability > tags[j].probability
		}
		return tags[i].slug < tags[j].slug
	})
	return tags, nil
}

// enlargeThumbnail doubles a small thumbnail, which raised recall from 88% to
// 95% in the same trial. Formats Go cannot decode are sent unchanged.
func enlargeThumbnail(dataURL string) (mediaType, encoded string, err error) {
	header, encoded, found := strings.Cut(dataURL, ";base64,")
	if !found || !strings.HasPrefix(header, "data:image/") {
		return "", "", fmt.Errorf("thumbnail is not a base64 image")
	}
	mediaType = strings.TrimPrefix(header, "data:")
	data, err := base64.StdEncoding.DecodeString(encoded)
	if err != nil {
		return "", "", fmt.Errorf("decoding thumbnail: %w", err)
	}
	config, _, err := image.DecodeConfig(bytes.NewReader(data))
	if err != nil || config.Width > 960 || config.Height > 960 {
		return mediaType, encoded, nil
	}
	source, _, err := image.Decode(bytes.NewReader(data))
	if err != nil {
		return "", "", fmt.Errorf("decoding thumbnail image: %w", err)
	}
	enlarged := image.NewRGBA(image.Rect(0, 0, config.Width*2, config.Height*2))
	draw.CatmullRom.Scale(enlarged, enlarged.Bounds(), source, source.Bounds(), draw.Src, nil)
	var out bytes.Buffer
	if err := jpeg.Encode(&out, enlarged, &jpeg.Options{Quality: 90}); err != nil {
		return "", "", fmt.Errorf("encoding enlarged thumbnail: %w", err)
	}
	return "image/jpeg", base64.StdEncoding.EncodeToString(out.Bytes()), nil
}
