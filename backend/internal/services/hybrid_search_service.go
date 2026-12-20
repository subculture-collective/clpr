package services

import (
	"context"
	"fmt"
	"log"
	"sort"
	"time"

	"git.subcult.tv/subculture-collective/clpr/internal/models"
	"git.subcult.tv/subculture-collective/clpr/pkg/metrics"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgxpool"
	"github.com/pgvector/pgvector-go"
	"github.com/redis/go-redis/v9"
)

// HybridSearchService orchestrates BM25 + vector similarity search
type HybridSearchService struct {
	pool              *pgxpool.Pool
	openSearchService *OpenSearchService
	embeddingService  *EmbeddingService
	redisClient       *redis.Client
}

// HybridSearchConfig holds configuration for hybrid search
type HybridSearchConfig struct {
	Pool              *pgxpool.Pool
	OpenSearchService *OpenSearchService
	EmbeddingService  *EmbeddingService
	RedisClient       *redis.Client
}

// NewHybridSearchService creates a new hybrid search service
func NewHybridSearchService(config *HybridSearchConfig) *HybridSearchService {
	return &HybridSearchService{
		pool:              config.Pool,
		openSearchService: config.OpenSearchService,
		embeddingService:  config.EmbeddingService,
		redisClient:       config.RedisClient,
	}
}

// hybridPool is how many of the best text matches are reordered. It is the
// same for every page, so pages neither repeat nor skip clips; later pages
// continue in text order. The text search returns at most this many per query
// (MaxResultSize in DefaultSearchLimits).
const hybridPool = 100

// Search finds clips by text and orders the best matches by text relevance and
// meaning together. Other sort orders, and other kinds of result, come from the
// text search alone.
func (s *HybridSearchService) Search(ctx context.Context, req *models.SearchRequest) (*models.SearchResponse, error) {
	searchStart := time.Now()
	textSearch := func() (*models.SearchResponse, error) {
		result, err := s.openSearchService.Search(ctx, req)
		s.recordSearchMetrics("bm25", searchStart, result, err)
		return result, err
	}

	if s.embeddingService == nil || req.Query == "" ||
		(req.Sort != "" && req.Sort != "relevance") ||
		(req.Type != "" && req.Type != "all" && req.Type != "clips") ||
		req.Page*req.Limit > hybridPool {
		return textSearch()
	}

	candidates, queryEmbedding, err := s.getBM25CandidatesWithEmbedding(ctx, req, hybridPool)
	if err != nil {
		metrics.SearchFallbackTotal.WithLabelValues("embedding_error").Inc()
		return textSearch()
	}

	if hits := candidates.Results.Clips; len(hits) > 0 {
		vectorStart := time.Now()
		clips, distances, err := s.loadCandidates(ctx, hits, queryEmbedding)
		metrics.VectorSearchDuration.Observe(float64(time.Since(vectorStart).Milliseconds()))
		if err != nil {
			log.Printf("Warning: vector re-ranking failed, falling back to BM25: %v", err)
			metrics.SearchFallbackTotal.WithLabelValues("vector_search_error").Inc()
			return textSearch()
		}
		candidates.Results.Clips = copyTranscriptSnippets(fuseRankings(hits, clips, distances), hits)
	}

	// The candidates are one large first page; return the requested part.
	offset := (req.Page - 1) * req.Limit
	results := &candidates.Results
	results.Clips = pageOf(results.Clips, offset, req.Limit)
	results.Creators = pageOf(results.Creators, offset, req.Limit)
	results.Games = pageOf(results.Games, offset, req.Limit)
	results.Tags = pageOf(results.Tags, offset, req.Limit)
	candidates.Meta.Page = req.Page
	candidates.Meta.Limit = req.Limit
	candidates.Meta.TotalPages = 0
	if req.Limit > 0 {
		candidates.Meta.TotalPages = (candidates.Meta.TotalItems + req.Limit - 1) / req.Limit
	}

	s.recordSearchMetrics("hybrid", searchStart, candidates, nil)
	return candidates, nil
}

func pageOf[T any](items []T, offset, limit int) []T {
	start := min(offset, len(items))
	return items[start:min(start+limit, len(items))]
}

// fuseRankings orders clips by reciprocal rank fusion of their text rank (their
// position in hits) and their rank by distance to the query. Text counts
// double, so an exact title stays on top. A clip without an embedding has no
// distance and uses its text rank for both. Hits missing from clips are left
// out: they are no longer public.
func fuseRankings(hits []models.Clip, clips map[uuid.UUID]models.Clip, distances map[uuid.UUID]float64) []models.Clip {
	near := make([]uuid.UUID, 0, len(distances))
	for _, hit := range hits {
		if _, ok := distances[hit.ID]; ok {
			near = append(near, hit.ID)
		}
	}
	sort.SliceStable(near, func(i, j int) bool { return distances[near[i]] < distances[near[j]] })
	vectorRank := make(map[uuid.UUID]int, len(near))
	for rank, id := range near {
		vectorRank[id] = rank
	}

	const k = 61 // the usual fusion constant, for ranks counted from zero
	scores := make(map[uuid.UUID]float64, len(hits))
	fused := make([]models.Clip, 0, len(hits))
	for textRank, hit := range hits {
		clip, ok := clips[hit.ID]
		if !ok {
			continue
		}
		rank, ok := vectorRank[hit.ID]
		if !ok {
			rank = textRank
		}
		scores[hit.ID] = 2/float64(k+textRank) + 1/float64(k+rank)
		fused = append(fused, clip)
	}
	sort.SliceStable(fused, func(i, j int) bool { return scores[fused[i].ID] > scores[fused[j].ID] })
	return fused
}

// getBM25CandidatesWithEmbedding retrieves BM25 candidates and generates query embedding
// This helper method extracts common logic used by both Search and SearchWithScores
func (s *HybridSearchService) getBM25CandidatesWithEmbedding(ctx context.Context, req *models.SearchRequest, candidateLimit int) (*models.SearchResponse, []float32, error) {
	candidateReq := *req
	candidateReq.Limit = candidateLimit
	candidateReq.Page = 1 // Get from first page

	bm25Start := time.Now()
	bm25Results, err := s.openSearchService.Search(ctx, &candidateReq)
	metrics.BM25SearchDuration.Observe(float64(time.Since(bm25Start).Milliseconds()))

	if err != nil {
		return nil, nil, fmt.Errorf("BM25 search failed: %w", err)
	}

	// Generate query embedding
	queryEmbedding, err := s.embeddingService.GenerateEmbedding(ctx, req.Query)
	if err != nil {
		log.Printf("Warning: failed to generate query embedding: %v", err)
		return nil, nil, err
	}

	return bm25Results, queryEmbedding, nil
}

// loadCandidates reads the public clips among the hits from the database, with
// the distance to the query of those that have an embedding.
func (s *HybridSearchService) loadCandidates(ctx context.Context, hits []models.Clip, queryEmbedding []float32) (map[uuid.UUID]models.Clip, map[uuid.UUID]float64, error) {
	ids := make([]uuid.UUID, len(hits))
	for i, hit := range hits {
		ids[i] = hit.ID
	}
	rows, err := s.pool.Query(ctx, `
		SELECT
			id, twitch_clip_id, twitch_clip_url, embed_url, title,
			creator_name, creator_id, broadcaster_name, broadcaster_id,
			game_id, game_name, language, thumbnail_url, duration,
			view_count, created_at, imported_at, vote_score, comment_count,
			favorite_count, is_featured, is_nsfw, is_removed, removed_reason,
			embedding <=> $1
		FROM clips
		WHERE id = ANY($2) AND NOT is_removed AND NOT is_hidden AND NOT dmca_removed
	`, pgvector.NewVector(queryEmbedding), ids)
	if err != nil {
		return nil, nil, fmt.Errorf("failed to query candidates: %w", err)
	}
	defer rows.Close()

	clips := make(map[uuid.UUID]models.Clip, len(hits))
	distances := make(map[uuid.UUID]float64, len(hits))
	for rows.Next() {
		var clip models.Clip
		var distance *float64
		if err := rows.Scan(
			&clip.ID, &clip.TwitchClipID, &clip.TwitchClipURL, &clip.EmbedURL,
			&clip.Title, &clip.CreatorName, &clip.CreatorID, &clip.BroadcasterName,
			&clip.BroadcasterID, &clip.GameID, &clip.GameName, &clip.Language,
			&clip.ThumbnailURL, &clip.Duration, &clip.ViewCount, &clip.CreatedAt,
			&clip.ImportedAt, &clip.VoteScore, &clip.CommentCount, &clip.FavoriteCount,
			&clip.IsFeatured, &clip.IsNSFW, &clip.IsRemoved, &clip.RemovedReason,
			&distance,
		); err != nil {
			return nil, nil, fmt.Errorf("failed to scan candidate: %w", err)
		}
		clips[clip.ID] = clip
		if distance != nil {
			distances[clip.ID] = *distance
		}
	}
	return clips, distances, rows.Err()
}

// SearchWithScores performs hybrid search and includes similarity scores in response
func (s *HybridSearchService) SearchWithScores(ctx context.Context, req *models.SearchRequest) (*models.SearchResponseWithScores, error) {
	// If semantic search is disabled or embedding service not available, fall back to BM25 only
	if s.embeddingService == nil || req.Query == "" {
		baseResponse, err := s.openSearchService.Search(ctx, req)
		if err != nil {
			return nil, err
		}

		// Convert to response with scores (no semantic scores available)
		return &models.SearchResponseWithScores{
			SearchResponse: *baseResponse,
			Scores:         []models.ClipScore{},
		}, nil
	}

	// Calculate candidate pool size - fetch enough candidates to support pagination
	// We need to fetch candidates for all pages up to the requested page
	totalNeeded := req.Page * req.Limit
	candidateLimit := totalNeeded * 5
	if candidateLimit > 500 {
		candidateLimit = 500 // Cap at 500 to maintain performance
	}
	if candidateLimit < 100 {
		candidateLimit = 100 // Minimum of 100 for quality re-ranking
	}
	candidates, queryEmbedding, err := s.getBM25CandidatesWithEmbedding(ctx, req, candidateLimit)
	if err != nil {
		// Fall back to BM25 results on error
		baseResponse, err := s.openSearchService.Search(ctx, req)
		if err != nil {
			return nil, err
		}
		return &models.SearchResponseWithScores{
			SearchResponse: *baseResponse,
			Scores:         []models.ClipScore{},
		}, nil
	}

	if len(candidates.Results.Clips) == 0 {
		return &models.SearchResponseWithScores{
			SearchResponse: *candidates,
			Scores:         []models.ClipScore{},
		}, nil
	}

	// Extract candidate IDs
	candidateIDs := make([]string, len(candidates.Results.Clips))
	for i, clip := range candidates.Results.Clips {
		candidateIDs[i] = clip.ID.String()
	}

	// Re-rank with scores - calculate offset for the current page within all candidates
	offset := (req.Page - 1) * req.Limit
	rerankedClips, scores, err := s.rerankByVectorSimilarityWithScores(ctx, candidateIDs, queryEmbedding, req.Limit, offset)
	if err != nil {
		log.Printf("Warning: vector re-ranking failed, falling back to BM25: %v", err)
		baseResponse, err := s.openSearchService.Search(ctx, req)
		if err != nil {
			return nil, err
		}
		return &models.SearchResponseWithScores{
			SearchResponse: *baseResponse,
			Scores:         []models.ClipScore{},
		}, nil
	}

	// Build response with scores
	response := &models.SearchResponseWithScores{
		SearchResponse: models.SearchResponse{
			Query:   req.Query,
			Results: models.EmptySearchResults(),
			Counts: models.SearchCounts{
				Clips: candidates.Counts.Clips,
			},
			Facets: candidates.Facets,
			Meta: models.SearchMeta{
				Page:       req.Page,
				Limit:      req.Limit,
				TotalItems: candidates.Counts.Clips,
			},
		},
		Scores: scores,
	}
	response.SearchResponse.Results.Clips = copyTranscriptSnippets(rerankedClips, candidates.Results.Clips)

	if req.Limit > 0 {
		response.SearchResponse.Meta.TotalPages = (response.SearchResponse.Meta.TotalItems + req.Limit - 1) / req.Limit
	}

	return response, nil
}

// rerankByVectorSimilarityWithScores re-ranks clips and includes similarity scores
func (s *HybridSearchService) rerankByVectorSimilarityWithScores(ctx context.Context, candidateIDs []string, queryEmbedding []float32, limit, offset int) ([]models.Clip, []models.ClipScore, error) {
	if len(candidateIDs) == 0 {
		return []models.Clip{}, []models.ClipScore{}, nil
	}

	queryVector := pgvector.NewVector(queryEmbedding)

	query := `
		SELECT 
			id, twitch_clip_id, twitch_clip_url, embed_url, title,
			creator_name, creator_id, broadcaster_name, broadcaster_id,
			game_id, game_name, language, thumbnail_url, duration,
			view_count, created_at, imported_at, vote_score, comment_count,
			favorite_count, is_featured, is_nsfw, is_removed, removed_reason,
			embedding <=> $1 AS similarity_distance
		FROM clips
		WHERE id = ANY($2)
			AND embedding IS NOT NULL
			AND is_removed = false
		ORDER BY embedding <=> $1
		LIMIT $3 OFFSET $4
	`

	rows, err := s.pool.Query(ctx, query, queryVector, candidateIDs, limit, offset)
	if err != nil {
		return nil, nil, fmt.Errorf("failed to query vector similarity: %w", err)
	}
	defer rows.Close()

	clips := []models.Clip{}
	scores := []models.ClipScore{}

	for rows.Next() {
		var clip models.Clip
		var similarityDistance float64

		err := rows.Scan(
			&clip.ID, &clip.TwitchClipID, &clip.TwitchClipURL, &clip.EmbedURL,
			&clip.Title, &clip.CreatorName, &clip.CreatorID, &clip.BroadcasterName,
			&clip.BroadcasterID, &clip.GameID, &clip.GameName, &clip.Language,
			&clip.ThumbnailURL, &clip.Duration, &clip.ViewCount, &clip.CreatedAt,
			&clip.ImportedAt, &clip.VoteScore, &clip.CommentCount, &clip.FavoriteCount,
			&clip.IsFeatured, &clip.IsNSFW, &clip.IsRemoved, &clip.RemovedReason,
			&similarityDistance,
		)

		if err != nil {
			return nil, nil, fmt.Errorf("failed to scan clip: %w", err)
		}

		clips = append(clips, clip)

		// Convert cosine distance to similarity score in [0,1] range.
		// The pgvector '<=>' operator returns cosine distance in [0,2]:
		//   0 = identical vectors (perfect match)
		//   1 = orthogonal vectors (no similarity)
		//   2 = opposite vectors (completely different)
		// We normalize to similarity score: 1.0 - (distance / 2.0)
		//   distance 0 (identical)   => similarity 1.0 (maximum)
		//   distance 1 (orthogonal)  => similarity 0.5
		//   distance 2 (opposite)    => similarity 0.0 (minimum)
		similarityScore := 1.0 - (similarityDistance / 2.0)

		scores = append(scores, models.ClipScore{
			ClipID:          clip.ID,
			SimilarityScore: similarityScore,
			SimilarityRank:  len(scores) + 1,
		})
	}

	if err := rows.Err(); err != nil {
		return nil, nil, fmt.Errorf("error iterating clips: %w", err)
	}

	return clips, scores, nil
}

// recordSearchMetrics records Prometheus metrics for search queries
func (s *HybridSearchService) recordSearchMetrics(searchType string, start time.Time, result *models.SearchResponse, err error) {
	duration := float64(time.Since(start).Milliseconds())
	status := "success"
	if err != nil {
		status = "error"
	}

	metrics.SearchQueriesTotal.WithLabelValues(searchType, status).Inc()
	metrics.SearchQueryDuration.WithLabelValues(searchType).Observe(duration)

	if result != nil {
		resultCount := float64(len(result.Results.Clips))
		metrics.SearchResultsCount.WithLabelValues(searchType).Observe(resultCount)

		if resultCount == 0 {
			metrics.SearchZeroResultsTotal.WithLabelValues(searchType).Inc()
		}
	}
}

// copyTranscriptSnippets puts the transcript highlights of the BM25 hits on
// the reranked clips, which are read again from the database without them.
func copyTranscriptSnippets(reranked, hits []models.Clip) []models.Clip {
	snippets := map[uuid.UUID]*string{}
	for _, hit := range hits {
		if hit.TranscriptSnippet != nil {
			snippets[hit.ID] = hit.TranscriptSnippet
		}
	}
	for i := range reranked {
		if snippet, ok := snippets[reranked[i].ID]; ok {
			reranked[i].TranscriptSnippet = snippet
		}
	}
	return reranked
}
