package services

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"math"
	"net/http"
	"strings"
	"time"

	"git.subcult.tv/subculture-collective/clpr/internal/models"
	"git.subcult.tv/subculture-collective/clpr/pkg/opensearch"
	"git.subcult.tv/subculture-collective/clpr/pkg/utils"
	"github.com/google/uuid"
	"github.com/opensearch-project/opensearch-go/v2/opensearchapi"
)

// SearchIndexerService handles indexing operations for OpenSearch
type SearchIndexerService struct {
	osClient *opensearch.Client
}

// NewSearchIndexerService creates a new SearchIndexerService
func NewSearchIndexerService(osClient *opensearch.Client) *SearchIndexerService {
	return &SearchIndexerService{
		osClient: osClient,
	}
}

const (
	ClipsIndex = "clips"
	UsersIndex = "users"
	GamesIndex = "games"
	TagsIndex  = "tags"
)

// InitializeIndices creates all required indices with proper mappings
func (s *SearchIndexerService) InitializeIndices(ctx context.Context) error {
	indices := map[string]string{
		ClipsIndex: getClipIndexMapping(),
		UsersIndex: getUserIndexMapping(),
		GamesIndex: getGameIndexMapping(),
		TagsIndex:  getTagIndexMapping(),
	}

	for indexName, mapping := range indices {
		if err := s.createIndexIfNotExists(ctx, indexName, mapping); err != nil {
			return fmt.Errorf("failed to create index %s: %w", indexName, err)
		}
		utils.Info("Index ready", map[string]interface{}{"index": indexName})
	}

	return s.addTranscriptField(ctx)
}

// transcriptField is the mapping of a clip's transcript. Clip indices created
// before transcripts were searchable do not have it.
const transcriptField = `"transcript": {
"type": "text",
"analyzer": "standard_multilang",
"fields": {
"en": {"type": "text", "analyzer": "english_analyzer"}
}
}`

// addTranscriptField adds the transcript mapping to an existing clips index; it
// changes nothing when the index has it.
func (s *SearchIndexerService) addTranscriptField(ctx context.Context) error {
	res, err := opensearchapi.IndicesPutMappingRequest{
		Index: []string{ClipsIndex},
		Body:  strings.NewReader(`{"properties": {` + transcriptField + `}}`),
	}.Do(ctx, s.osClient.GetClient())
	if err != nil {
		return fmt.Errorf("failed to update clips mapping: %w", err)
	}
	defer res.Body.Close()
	if res.IsError() {
		return fmt.Errorf("failed to update clips mapping: %s", res.Status())
	}
	return nil
}

// createIndexIfNotExists creates an index if it doesn't exist
func (s *SearchIndexerService) createIndexIfNotExists(ctx context.Context, indexName, mapping string) error {
	// Check if index exists
	req := opensearchapi.IndicesExistsRequest{
		Index: []string{indexName},
	}

	res, err := req.Do(ctx, s.osClient.GetClient())
	if err != nil {
		return fmt.Errorf("failed to check index existence: %w", err)
	}
	defer res.Body.Close()

	// If index exists (200), return
	if res.StatusCode == 200 {
		return nil
	}

	// Create index
	createReq := opensearchapi.IndicesCreateRequest{
		Index: indexName,
		Body:  strings.NewReader(mapping),
	}

	createRes, err := createReq.Do(ctx, s.osClient.GetClient())
	if err != nil {
		return fmt.Errorf("failed to create index: %w", err)
	}
	defer createRes.Body.Close()

	if createRes.IsError() {
		body, _ := io.ReadAll(createRes.Body)
		return fmt.Errorf("failed to create index: %s - %s", createRes.Status(), string(body))
	}

	return nil
}

// IndexClip indexes a single clip
func (s *SearchIndexerService) IndexClip(ctx context.Context, clip *models.Clip) error {
	return s.indexDocument(ctx, ClipsIndex, clip.ID.String(), clipDocument(clip))
}

// clipDocument builds the search document of a clip
func clipDocument(clip *models.Clip) map[string]interface{} {
	// Calculate engagement score (combines votes, comments, favorites, views)
	engagementScore := calculateEngagementScore(clip)

	// Calculate recency score (higher for newer clips)
	recencyScore := calculateRecencyScore(clip)

	doc := map[string]interface{}{
		"id":               clip.ID.String(),
		"twitch_clip_id":   clip.TwitchClipID,
		"twitch_clip_url":  clip.TwitchClipURL,
		"embed_url":        clip.EmbedURL,
		"thumbnail_url":    clip.ThumbnailURL,
		"duration":         clip.Duration,
		"title":            clip.Title,
		"creator_name":     clip.CreatorName,
		"creator_id":       clip.CreatorID,
		"broadcaster_name": clip.BroadcasterName,
		"broadcaster_id":   clip.BroadcasterID,
		"game_id":          clip.GameID,
		"game_name":        clip.GameName,
		"language":         clip.Language,
		"view_count":       clip.ViewCount,
		"vote_score":       clip.VoteScore,
		"comment_count":    clip.CommentCount,
		"favorite_count":   clip.FavoriteCount,
		"is_featured":      clip.IsFeatured,
		"is_nsfw":          clip.IsNSFW,
		"is_removed":       clip.IsRemoved,
		"is_hidden":        clip.IsHidden,
		"dmca_removed":     clip.DMCARemoved,
		"created_at":       clip.CreatedAt,
		"imported_at":      clip.ImportedAt,
		"engagement_score": engagementScore,
		"recency_score":    recencyScore,
	}

	// Preserve submission provenance without making it a search eligibility rule
	if clip.SubmittedByUserID != nil {
		doc["submitted_by_user_id"] = clip.SubmittedByUserID.String()
	}
	if clip.Transcript != nil {
		doc["transcript"] = *clip.Transcript
	}

	return doc
}

// userDocument builds the search document of a user from public fields only
func userDocument(user *models.User) map[string]interface{} {
	return map[string]interface{}{
		"id":           user.ID.String(),
		"twitch_id":    user.TwitchID,
		"username":     user.Username,
		"display_name": user.DisplayName,
		"bio":          user.Bio,
		"karma_points": user.KarmaPoints,
		"role":         user.Role,
		"is_banned":    user.IsBanned,
		"created_at":   user.CreatedAt,
	}
}

// tagDocument builds the search document of a tag
func tagDocument(tag *models.Tag) map[string]interface{} {
	return map[string]interface{}{
		"id":          tag.ID.String(),
		"name":        tag.Name,
		"slug":        tag.Slug,
		"description": tag.Description,
		"usage_count": tag.UsageCount,
		"created_at":  tag.CreatedAt,
	}
}

// IndexGame indexes a single game
func (s *SearchIndexerService) IndexGame(ctx context.Context, game *models.GameEntity) error {
	// For search indexing, we need the game ID as a string (TwitchGameID)
	// and the clip count which requires querying or passing in
	doc := map[string]interface{}{
		"id":   game.TwitchGameID,
		"name": game.Name,
		// Note: clip_count would need to be computed or passed separately
		// For now, omitting it to avoid errors
	}

	return s.indexDocument(ctx, GamesIndex, game.TwitchGameID, doc)
}

// indexDocument is a helper to index any document
func (s *SearchIndexerService) indexDocument(ctx context.Context, indexName, docID string, doc map[string]interface{}) error {
	data, err := json.Marshal(doc)
	if err != nil {
		return fmt.Errorf("failed to marshal document: %w", err)
	}

	req := opensearchapi.IndexRequest{
		Index:      indexName,
		DocumentID: docID,
		Body:       bytes.NewReader(data),
		Refresh:    "false", // Don't force refresh for performance
	}

	res, err := req.Do(ctx, s.osClient.GetClient())
	if err != nil {
		return fmt.Errorf("failed to index document: %w", err)
	}
	defer res.Body.Close()

	if res.IsError() {
		body, _ := io.ReadAll(res.Body)
		return fmt.Errorf("failed to index document: %s - %s", res.Status(), string(body))
	}

	return nil
}

// DeleteClip removes a clip from the index
func (s *SearchIndexerService) DeleteClip(ctx context.Context, clipID uuid.UUID) error {
	return s.deleteDocument(ctx, ClipsIndex, clipID.String())
}

// DeleteUser removes a user from the index
func (s *SearchIndexerService) DeleteUser(ctx context.Context, userID uuid.UUID) error {
	return s.deleteDocument(ctx, UsersIndex, userID.String())
}

// DeleteTag removes a tag from the index
func (s *SearchIndexerService) DeleteTag(ctx context.Context, tagID uuid.UUID) error {
	return s.deleteDocument(ctx, TagsIndex, tagID.String())
}

// deleteDocument is a helper to delete any document
func (s *SearchIndexerService) deleteDocument(ctx context.Context, indexName, docID string) error {
	req := opensearchapi.DeleteRequest{
		Index:      indexName,
		DocumentID: docID,
		Refresh:    "false",
	}

	res, err := req.Do(ctx, s.osClient.GetClient())
	if err != nil {
		return fmt.Errorf("failed to delete document: %w", err)
	}
	defer res.Body.Close()

	// 404 is acceptable (document doesn't exist)
	if res.IsError() && res.StatusCode != 404 {
		body, _ := io.ReadAll(res.Body)
		return fmt.Errorf("failed to delete document: %s - %s", res.Status(), string(body))
	}

	return nil
}

// calculateEngagementScore computes an engagement score based on interactions
func calculateEngagementScore(clip *models.Clip) float64 {
	// Weighted combination of different engagement metrics
	// Vote score has highest weight, then comments, favorites, and views
	voteWeight := 10.0
	commentWeight := 5.0
	favoriteWeight := 3.0
	viewWeight := 0.01

	score := float64(clip.VoteScore)*voteWeight +
		float64(clip.CommentCount)*commentWeight +
		float64(clip.FavoriteCount)*favoriteWeight +
		float64(clip.ViewCount)*viewWeight

	return score
}

// calculateRecencyScore computes a recency score based on creation date
func calculateRecencyScore(clip *models.Clip) float64 {
	// Calculate days since creation
	daysSince := time.Since(clip.CreatedAt).Hours() / 24.0

	// Exponential decay: newer clips get higher scores
	// Score decreases by 50% every 7 days
	// Using formula: score = initial * exp(-ln(2) * days / halfLife)
	// where halfLife = 7 days
	halfLife := 7.0
	score := 100.0 * math.Exp(-math.Ln2*daysSince/halfLife)

	return score
}

// BulkIndexClips indexes multiple clips in a batch
func (s *SearchIndexerService) BulkIndexClips(ctx context.Context, clips []models.Clip) error {
	if len(clips) == 0 {
		return nil
	}

	docs := make([]SearchDocument, len(clips))
	for i := range clips {
		docs[i] = ClipSearchDocument(&clips[i])
	}
	return s.bulkIndex(ctx, ClipsIndex, docs)
}

// SearchDocument is one document of a search index
type SearchDocument struct {
	ID   string
	Body map[string]interface{}
}

// ClipSearchDocument returns the search document of a clip
func ClipSearchDocument(clip *models.Clip) SearchDocument {
	return SearchDocument{ID: clip.ID.String(), Body: clipDocument(clip)}
}

// UserSearchDocument returns the search document of a user
func UserSearchDocument(user *models.User) SearchDocument {
	return SearchDocument{ID: user.ID.String(), Body: userDocument(user)}
}

// TagSearchDocument returns the search document of a tag
func TagSearchDocument(tag *models.Tag) SearchDocument {
	return SearchDocument{ID: tag.ID.String(), Body: tagDocument(tag)}
}

// GameSearchDocument returns the search document of a Twitch category
func GameSearchDocument(game *models.GameSearchResult) SearchDocument {
	return SearchDocument{ID: game.ID, Body: gameDocument(game)}
}

// bulkIndex writes documents, replacing the ones the index already has
func (s *SearchIndexerService) bulkIndex(ctx context.Context, index string, docs []SearchDocument) error {
	var buf bytes.Buffer
	enc := json.NewEncoder(&buf)
	for _, doc := range docs {
		meta := map[string]interface{}{"index": map[string]interface{}{"_index": index, "_id": doc.ID}}
		if err := enc.Encode(meta); err != nil {
			return fmt.Errorf("failed to encode bulk action: %w", err)
		}
		if err := enc.Encode(doc.Body); err != nil {
			return fmt.Errorf("failed to encode document: %w", err)
		}
	}
	return s.bulkRequest(ctx, &buf)
}

// ReplaceRange makes the index hold exactly these documents for the IDs after
// "after" up to the last document, or to the end of the index when final is
// set. Documents must be in ID order, and "" starts at the first ID.
func (s *SearchIndexerService) ReplaceRange(ctx context.Context, index, after string, final bool, docs []SearchDocument) error {
	ids := make([]string, len(docs))
	for i, doc := range docs {
		ids[i] = doc.ID
	}
	if len(docs) > 0 {
		if err := s.bulkIndex(ctx, index, docs); err != nil {
			return err
		}
	}
	bounds := map[string]interface{}{"gt": after}
	if !final {
		if len(docs) == 0 {
			return nil
		}
		bounds["lte"] = ids[len(ids)-1]
	}
	return s.deleteByQuery(ctx, index, map[string]interface{}{"bool": map[string]interface{}{
		"filter":   []interface{}{map[string]interface{}{"range": map[string]interface{}{"id": bounds}}},
		"must_not": []interface{}{map[string]interface{}{"terms": map[string]interface{}{"id": ids}}},
	}})
}

// DeleteClips removes clips from the index; clips it does not hold are ignored
func (s *SearchIndexerService) DeleteClips(ctx context.Context, ids []uuid.UUID) error {
	const batch = 10000 // an OpenSearch terms query takes at most 65,536
	for start := 0; start < len(ids); start += batch {
		terms := map[string]interface{}{"terms": map[string]interface{}{"id": ids[start:min(start+batch, len(ids))]}}
		if err := s.deleteByQuery(ctx, ClipsIndex, terms); err != nil {
			return err
		}
	}
	return nil
}

func (s *SearchIndexerService) deleteByQuery(ctx context.Context, index string, query map[string]interface{}) error {
	body, err := json.Marshal(map[string]interface{}{"query": query})
	if err != nil {
		return fmt.Errorf("failed to encode delete query: %w", err)
	}
	res, err := opensearchapi.DeleteByQueryRequest{
		Index:     []string{index},
		Body:      bytes.NewReader(body),
		Conflicts: "proceed",
	}.Do(ctx, s.osClient.GetClient())
	if err != nil {
		return fmt.Errorf("delete by query failed: %w", err)
	}
	defer res.Body.Close()
	if res.IsError() {
		return fmt.Errorf("delete by query error: %s", res.Status())
	}
	var result struct {
		Failures []json.RawMessage `json:"failures"`
	}
	if err := json.NewDecoder(res.Body).Decode(&result); err != nil {
		return fmt.Errorf("failed to parse delete by query response: %w", err)
	}
	if len(result.Failures) > 0 {
		return fmt.Errorf("delete by query left %d documents", len(result.Failures))
	}
	return nil
}

// bulkRequest performs a bulk request
func (s *SearchIndexerService) bulkRequest(ctx context.Context, body *bytes.Buffer) error {
	req := opensearchapi.BulkRequest{
		Body: body,
	}

	res, err := req.Do(ctx, s.osClient.GetClient())
	if err != nil {
		return fmt.Errorf("bulk request failed: %w", err)
	}
	defer res.Body.Close()

	if res.IsError() {
		bodyBytes, _ := io.ReadAll(res.Body)
		return fmt.Errorf("bulk request error: %s - %s", res.Status(), string(bodyBytes))
	}

	// Parse response to check for item-level errors
	var bulkRes struct {
		Errors bool `json:"errors"`
		Items  []map[string]struct {
			Status int `json:"status"`
			Error  *struct {
				Type string `json:"type"`
			} `json:"error"`
		} `json:"items"`
	}
	if err := json.NewDecoder(res.Body).Decode(&bulkRes); err != nil {
		return fmt.Errorf("failed to parse bulk response: %w", err)
	}

	if bulkRes.Errors {
		for _, item := range bulkRes.Items {
			for action, result := range item {
				if result.Error != nil {
					// Report the cause without echoing document values from the reason.
					return fmt.Errorf("bulk item rejected: action=%s status=%d type=%s", action, result.Status, result.Error.Type)
				}
			}
		}
		return fmt.Errorf("bulk response reported item-level errors")
	}

	return nil
}

// Index mapping definitions with proper analyzers

func getClipIndexMapping() string {
	return `{
"settings": {
"analysis": {
"analyzer": {
"english_analyzer": {
"type": "standard",
"stopwords": "_english_"
},
"spanish_analyzer": {
"type": "standard",
"stopwords": "_spanish_"
},
"french_analyzer": {
"type": "standard",
"stopwords": "_french_"
},
"german_analyzer": {
"type": "standard",
"stopwords": "_german_"
},
"standard_multilang": {
"type": "standard"
}
}
},
"index": {
"number_of_shards": 1,
"number_of_replicas": 0
}
},
"mappings": {
"properties": {
"id": {"type": "keyword"},
"twitch_clip_id": {"type": "keyword"},
"title": {
"type": "text",
"analyzer": "standard_multilang",
"fields": {
"keyword": {"type": "keyword"},
"en": {"type": "text", "analyzer": "english_analyzer"},
"es": {"type": "text", "analyzer": "spanish_analyzer"},
"fr": {"type": "text", "analyzer": "french_analyzer"},
"de": {"type": "text", "analyzer": "german_analyzer"}
}
},
` + transcriptField + `,
"creator_name": {
"type": "text",
"analyzer": "standard_multilang",
"fields": {
"keyword": {"type": "keyword"}
}
},
"creator_id": {"type": "keyword"},
"broadcaster_name": {
"type": "text",
"analyzer": "standard_multilang",
"fields": {
"keyword": {"type": "keyword"}
}
},
"broadcaster_id": {"type": "keyword"},
"game_id": {"type": "keyword"},
"game_name": {
"type": "text",
"analyzer": "standard_multilang",
"fields": {
"keyword": {"type": "keyword"}
}
},
"language": {"type": "keyword"},
"view_count": {"type": "integer"},
"vote_score": {"type": "integer"},
"comment_count": {"type": "integer"},
"favorite_count": {"type": "integer"},
"is_featured": {"type": "boolean"},
"is_nsfw": {"type": "boolean"},
"is_removed": {"type": "boolean"},
"submitted_by_user_id": {"type": "keyword"},
"created_at": {"type": "date"},
"imported_at": {"type": "date"},
"engagement_score": {"type": "float"},
"recency_score": {"type": "float"}
}
}
}`
}

func getUserIndexMapping() string {
	return `{
"settings": {
"analysis": {
"analyzer": {
"standard_multilang": {
"type": "standard"
}
}
},
"index": {
"number_of_shards": 1,
"number_of_replicas": 0
}
},
"mappings": {
"properties": {
"id": {"type": "keyword"},
"twitch_id": {"type": "keyword"},
"username": {
"type": "text",
"analyzer": "standard_multilang",
"fields": {
"keyword": {"type": "keyword"}
}
},
"display_name": {
"type": "text",
"analyzer": "standard_multilang",
"fields": {
"keyword": {"type": "keyword"}
}
},
"bio": {
"type": "text",
"analyzer": "standard_multilang"
},
"karma_points": {"type": "integer"},
"role": {"type": "keyword"},
"is_banned": {"type": "boolean"},
"created_at": {"type": "date"}
}
}
}`
}

func getGameIndexMapping() string {
	return `{
"settings": {
"analysis": {
"analyzer": {
"standard_multilang": {
"type": "standard"
}
}
},
"index": {
"number_of_shards": 1,
"number_of_replicas": 0
}
},
"mappings": {
"properties": {
"id": {"type": "keyword"},
"name": {
"type": "text",
"analyzer": "standard_multilang",
"fields": {
"keyword": {"type": "keyword"}
}
},
"clip_count": {"type": "integer"}
}
}
}`
}

func getTagIndexMapping() string {
	return `{
"settings": {
"analysis": {
"analyzer": {
"standard_multilang": {
"type": "standard"
}
}
},
"index": {
"number_of_shards": 1,
"number_of_replicas": 0
}
},
"mappings": {
"properties": {
"id": {"type": "keyword"},
"name": {
"type": "text",
"analyzer": "standard_multilang",
"fields": {
"keyword": {"type": "keyword"}
}
},
"slug": {"type": "keyword"},
"description": {
"type": "text",
"analyzer": "standard_multilang"
},
"usage_count": {"type": "integer"},
"created_at": {"type": "date"}
}
}
}`
}

// gameDocument builds the search document of a Twitch category
func gameDocument(game *models.GameSearchResult) map[string]interface{} {
	return map[string]interface{}{
		"id":         game.ID,
		"name":       game.Name,
		"clip_count": game.ClipCount,
	}
}

// UpdateClipTranscripts sets the transcript field of indexed clips (#87). A
// clip the index does not hold yet is skipped; the next full index run
// reads its transcript from the database.
func (s *SearchIndexerService) UpdateClipTranscripts(ctx context.Context, transcripts map[uuid.UUID]string) error {
	if len(transcripts) == 0 {
		return nil
	}
	var buf bytes.Buffer
	for id, text := range transcripts {
		meta, _ := json.Marshal(map[string]any{"update": map[string]any{"_index": ClipsIndex, "_id": id.String()}})
		doc, _ := json.Marshal(map[string]any{"doc": map[string]any{"transcript": text}})
		buf.Write(meta)
		buf.WriteByte('\n')
		buf.Write(doc)
		buf.WriteByte('\n')
	}
	res, err := opensearchapi.BulkRequest{Body: &buf}.Do(ctx, s.osClient.GetClient())
	if err != nil {
		return fmt.Errorf("bulk transcript update failed: %w", err)
	}
	defer res.Body.Close()
	if res.IsError() {
		return fmt.Errorf("bulk transcript update error: %s", res.Status())
	}
	var bulkRes struct {
		Items []map[string]struct {
			Status int `json:"status"`
			Error  *struct {
				Type string `json:"type"`
			} `json:"error"`
		} `json:"items"`
	}
	if err := json.NewDecoder(res.Body).Decode(&bulkRes); err != nil {
		return fmt.Errorf("failed to parse bulk response: %w", err)
	}
	for _, item := range bulkRes.Items {
		for _, result := range item {
			if result.Error != nil && result.Status != http.StatusNotFound {
				return fmt.Errorf("transcript update rejected: status=%d type=%s", result.Status, result.Error.Type)
			}
		}
	}
	return nil
}
