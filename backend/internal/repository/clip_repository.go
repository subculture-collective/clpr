package repository

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"time"

	"git.subcult.tv/subculture-collective/clpr/internal/models"
	"git.subcult.tv/subculture-collective/clpr/internal/utils"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"
)

const (
	// HotClipsMaterializedView is the name of the materialized view for hot clips
	HotClipsMaterializedView = "hot_clips_materialized"

	// Pagination limits for clip queries
	DefaultClipLimit = 50
	MaxClipLimit     = 1000
	MaxClipOffset    = 1000
)

// ClipRepository handles database operations for clips
type ClipRepository struct {
	pool    clipDB
	rawPool *pgxpool.Pool
	helper  *RepositoryHelper
}

var ErrSchedulerLockUnavailable = errors.New("scheduler advisory lock unavailable")

type clipDB interface {
	Begin(context.Context) (pgx.Tx, error)
	Exec(context.Context, string, ...any) (pgconn.CommandTag, error)
	Query(context.Context, string, ...any) (pgx.Rows, error)
	QueryRow(context.Context, string, ...any) pgx.Row
}

func (r *ClipRepository) TrySchedulerLock(ctx context.Context, name string) (func(), bool, error) {
	if r.rawPool == nil {
		return func() {}, true, nil
	}
	conn, err := r.rawPool.Acquire(ctx)
	if err != nil {
		return nil, false, err
	}
	var locked bool
	if err := conn.QueryRow(ctx, `SELECT pg_try_advisory_lock(hashtext($1))`, "clpr:"+name).Scan(&locked); err != nil {
		conn.Release()
		return nil, false, err
	}
	if !locked {
		conn.Release()
		return func() {}, false, nil
	}
	return func() {
		_, _ = conn.Exec(context.Background(), `SELECT pg_advisory_unlock(hashtext($1))`, "clpr:"+name)
		conn.Release()
	}, true, nil
}

// newSortExpression is the ordering key of the "new" feed sort. The cursor
// condition and the cursor value (see NewSortCursorValue) must use it too.
const newSortExpression = "COALESCE(c.submitted_at, c.created_at)"

// legacyCursorSecondsLimit separates cursor sort values written as Unix
// seconds (older "new" cursors) from Unix microseconds.
const legacyCursorSecondsLimit = 1e11

// NewSortCursorValue returns the cursor sort value for a clip in the "new"
// sort: COALESCE(submitted_at, created_at) as Unix microseconds. float64
// represents current Unix microsecond values exactly.
func NewSortCursorValue(clip *models.Clip) float64 {
	t := clip.CreatedAt
	if clip.SubmittedAt != nil {
		t = *clip.SubmittedAt
	}
	return float64(t.UnixMicro())
}

// NewSortCursorTime converts a "new" sort cursor value back into the
// timestamp compared against newSortExpression. Values that look like Unix
// seconds are accepted so cursors issued before this format still decode.
func NewSortCursorTime(sortValue float64) time.Time {
	if sortValue < legacyCursorSecondsLimit {
		return time.Unix(int64(sortValue), 0).UTC()
	}
	return time.UnixMicro(int64(sortValue)).UTC()
}

// hotRankExpression is the "hot" ordering key. calculate_hot_score is
// sign*log10(max(|score|,1)) - age_hours/12.5, and every row of one query sees
// the same NOW(), so ordering by it equals ordering by
// sign*log10(max(|score|,1)) + epoch(created_at)/45000. This form does not
// depend on the request time, so it can be used for the cursor as well:
// a cursor built from (vote_score, created_at) compares exactly.
func hotRankExpression(scoreExpr, createdAtExpr string) string {
	return fmt.Sprintf(
		"(SIGN(%[1]s)::float8 * LOG(GREATEST(ABS(%[1]s), 1)::float8) + EXTRACT(EPOCH FROM %[2]s)::float8 / 45000.0)",
		scoreExpr, createdAtExpr)
}

// risingRankExpression is the "rising" ordering key evaluated at a fixed
// snapshot time instead of NOW(). Its time dependence cannot be separated
// out, so the feed fixes the snapshot on the first page and carries it in
// the cursor; every page of a session then uses one ordering. Ages are
// clamped at zero so clips created after the snapshot cannot divide by zero.
func risingRankExpression(baseExpr, createdAtExpr, snapshotExpr string) string {
	return fmt.Sprintf(
		"((%s)::float8 * (1 + 1.0 / (GREATEST(EXTRACT(EPOCH FROM (%s - %s))::float8, 0) / 3600.0 + 2)))",
		baseExpr, snapshotExpr, createdAtExpr)
}

// risingBaseExpression is the rising score's engagement component.
const risingBaseExpression = "c.vote_score + (c.view_count / 100)"

// RisingCursorBase returns the rising engagement component for a clip, using
// the same integer arithmetic as risingBaseExpression.
func RisingCursorBase(clip *models.Clip) float64 {
	return float64(clip.VoteScore + clip.ViewCount/100)
}

// hasCustomDateRange reports whether the caller set date_from or date_to,
// which replaces the sort-specific timeframe windows.
func hasCustomDateRange(filters ClipFilters) bool {
	return (filters.DateFrom != nil && *filters.DateFrom != "") || (filters.DateTo != nil && *filters.DateTo != "")
}

// resolveSortSnapshot returns the time a "rising" feed is evaluated at: the
// cursor's snapshot when paginating, else the caller's, else now.
func resolveSortSnapshot(filters ClipFilters, cursor *utils.Cursor) time.Time {
	if cursor != nil && cursor.Snapshot != 0 {
		return utils.CursorTime(cursor.Snapshot)
	}
	if filters.SortSnapshot != nil {
		return filters.SortSnapshot.UTC().Truncate(time.Microsecond)
	}
	return time.Now().UTC().Truncate(time.Microsecond)
}

const clipSelectColumns = `
			id, twitch_clip_id, twitch_clip_url, embed_url, title,
			creator_name, creator_id, creator_account_id, broadcaster_name, broadcaster_id,
			game_id, game_name, language, thumbnail_url, duration,
			view_count, created_at, imported_at, vote_score, comment_count,
			favorite_count, is_featured, is_nsfw, is_removed, removed_reason, is_hidden,
			submitted_by_user_id, submitted_at,
			source_type, source_platform, source_url, source_id, source_metadata,
			duration_seconds, duration_verified, storage_provider, storage_bucket, storage_key,
			original_filename, mime_type, file_size_bytes,
			stream_source, status, video_url, processed_at, quality, start_time, end_time`

const clipSelectColumnsWithTrending = clipSelectColumns + `,
			trending_score, hot_score, popularity_index, engagement_count`

func scanClip(scanner interface{ Scan(...any) error }, clip *models.Clip, includeTrending bool) error {
	args := []any{
		&clip.ID, &clip.TwitchClipID, &clip.TwitchClipURL, &clip.EmbedURL, &clip.Title,
		&clip.CreatorName, &clip.CreatorID, &clip.CreatorAccountID, &clip.BroadcasterName, &clip.BroadcasterID,
		&clip.GameID, &clip.GameName, &clip.Language, &clip.ThumbnailURL, &clip.Duration,
		&clip.ViewCount, &clip.CreatedAt, &clip.ImportedAt, &clip.VoteScore, &clip.CommentCount,
		&clip.FavoriteCount, &clip.IsFeatured, &clip.IsNSFW, &clip.IsRemoved, &clip.RemovedReason, &clip.IsHidden,
		&clip.SubmittedByUserID, &clip.SubmittedAt,
		&clip.SourceType, &clip.SourcePlatform, &clip.SourceURL, &clip.SourceID, &clip.SourceMetadata,
		&clip.DurationSeconds, &clip.DurationVerified, &clip.StorageProvider, &clip.StorageBucket, &clip.StorageKey,
		&clip.OriginalFilename, &clip.MimeType, &clip.FileSizeBytes,
		&clip.StreamSource, &clip.Status, &clip.VideoURL, &clip.ProcessedAt, &clip.Quality, &clip.StartTime, &clip.EndTime,
	}
	if includeTrending {
		args = append(args, &clip.TrendingScore, &clip.HotScore, &clip.PopularityIndex, &clip.EngagementCount)
	}
	return scanner.Scan(args...)
}

// NewClipRepository creates a new ClipRepository
func NewClipRepository(pool *pgxpool.Pool) *ClipRepository {
	return &ClipRepository{
		pool:    pool,
		rawPool: pool,
		helper:  NewRepositoryHelper(pool),
	}
}

func normalizeClipSourceFields(clip *models.Clip) {
	if clip.SourceType == "" {
		clip.SourceType = "twitch"
	}
	if clip.SourcePlatform == "" {
		clip.SourcePlatform = "twitch"
	}
	if len(clip.SourceMetadata) == 0 {
		clip.SourceMetadata = json.RawMessage(`{}`)
	}
}

// Create inserts a new clip into the database
func (r *ClipRepository) Create(ctx context.Context, clip *models.Clip) error {
	return insertClip(ctx, r.pool, clip)
}

func insertClip(ctx context.Context, db execer, clip *models.Clip) error {
	normalizeClipSourceFields(clip)
	query := `
		INSERT INTO clips (
			id, twitch_clip_id, twitch_clip_url, embed_url, title,
			creator_name, creator_id, creator_account_id, broadcaster_name, broadcaster_id,
			game_id, game_name, language, thumbnail_url, duration,
			view_count, created_at, imported_at, vote_score, comment_count, favorite_count,
			is_featured, is_nsfw, is_removed, is_hidden,
			submitted_by_user_id, submitted_at,
			source_type, source_platform, source_url, source_id, source_metadata,
			duration_seconds, duration_verified, storage_provider, storage_bucket, storage_key,
			original_filename, mime_type, file_size_bytes,
			stream_source, status, video_url, processed_at, quality, start_time, end_time,
			twitch_video_id, twitch_vod_offset
		) VALUES (
			$1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11,
			-- Twitch sends only the category ID with a clip; the name is in games.
			COALESCE(NULLIF($12::varchar, ''), (SELECT LEFT(g.name, 100) FROM games g WHERE g.twitch_game_id = $11::varchar)),
			$13, $14, $15, $16, $17, $18,
			$19, $20, $21, $22, $23, $24, $25, $26, $27, $28, $29, $30, $31, $32,
			$33, $34, $35, $36, $37, $38, $39, $40, $41, $42, $43, $44, $45, $46, $47, $48, $49
		)
	`

	_, err := db.Exec(ctx, query,
		clip.ID, clip.TwitchClipID, clip.TwitchClipURL, clip.EmbedURL,
		clip.Title, clip.CreatorName, clip.CreatorID, clip.CreatorAccountID, clip.BroadcasterName,
		clip.BroadcasterID, clip.GameID, clip.GameName, clip.Language,
		clip.ThumbnailURL, clip.Duration, clip.ViewCount, clip.CreatedAt,
		clip.ImportedAt, clip.VoteScore, clip.CommentCount, clip.FavoriteCount,
		clip.IsFeatured, clip.IsNSFW, clip.IsRemoved, clip.IsHidden,
		clip.SubmittedByUserID, clip.SubmittedAt,
		clip.SourceType, clip.SourcePlatform, clip.SourceURL, clip.SourceID, clip.SourceMetadata,
		clip.DurationSeconds, clip.DurationVerified, clip.StorageProvider, clip.StorageBucket, clip.StorageKey,
		clip.OriginalFilename, clip.MimeType, clip.FileSizeBytes,
		clip.StreamSource, clip.Status, clip.VideoURL, clip.ProcessedAt, clip.Quality, clip.StartTime, clip.EndTime,
		clip.TwitchVideoID, clip.TwitchVODOffset,
	)

	if err != nil {
		return fmt.Errorf("failed to create clip: %w", err)
	}

	return nil
}

// PublishAutomatedClip idempotently publishes a Twitch-sourced clip to the
// main clips table. Existing human attribution and moderation fields are never
// overwritten; only provider-owned metadata is refreshed on subsequent runs.
func (r *ClipRepository) PublishAutomatedClip(ctx context.Context, clip *models.Clip) (*models.Clip, bool, error) {
	query := `
		INSERT INTO clips (
			id, twitch_clip_id, twitch_clip_url, embed_url, title,
			creator_name, creator_id, broadcaster_name, broadcaster_id,
			game_id, game_name, language, thumbnail_url, duration,
			view_count, created_at, imported_at, vote_score, comment_count, favorite_count,
			is_featured, is_nsfw, is_removed, is_hidden,
			submitted_by_user_id, submitted_at, twitch_video_id, twitch_vod_offset
		) VALUES (
			$1, $2, $3, $4, $5, $6, $7, $8, $9, $10,
			-- Twitch sends only the category ID with a clip; the name is in games.
			COALESCE(NULLIF($11::varchar, ''), (SELECT LEFT(g.name, 100) FROM games g WHERE g.twitch_game_id = $10::varchar)),
			$12, $13,
			$14, $15, $16, $17, $18, $19, $20, $21, $22, $23, $24, $25, $26, $27, $28
		)
		ON CONFLICT (twitch_clip_id) DO UPDATE SET
			twitch_video_id = EXCLUDED.twitch_video_id,
			twitch_vod_offset = EXCLUDED.twitch_vod_offset,
			twitch_clip_url = EXCLUDED.twitch_clip_url,
			embed_url = EXCLUDED.embed_url,
			title = CASE WHEN clips.title_source = 'twitch' THEN EXCLUDED.title ELSE clips.title END,
			creator_name = EXCLUDED.creator_name,
			creator_id = EXCLUDED.creator_id,
			broadcaster_name = EXCLUDED.broadcaster_name,
			broadcaster_id = EXCLUDED.broadcaster_id,
			game_id = EXCLUDED.game_id,
			game_name = COALESCE(EXCLUDED.game_name, clips.game_name),
			language = EXCLUDED.language,
			thumbnail_url = EXCLUDED.thumbnail_url,
			duration = EXCLUDED.duration,
			previous_view_count = CASE
				WHEN EXCLUDED.view_count > clips.view_count THEN clips.view_count
				ELSE clips.previous_view_count
			END,
			view_velocity = CASE
				WHEN EXCLUDED.view_count > clips.view_count THEN
					(EXCLUDED.view_count - clips.view_count)::DOUBLE PRECISION /
					GREATEST(EXTRACT(EPOCH FROM (NOW() - clips.view_count_observed_at)) / 3600.0, 0.25)
				ELSE clips.view_velocity
			END,
			view_count_observed_at = CASE
				WHEN EXCLUDED.view_count > clips.view_count THEN NOW()
				ELSE clips.view_count_observed_at
			END,
			view_count = GREATEST(clips.view_count, EXCLUDED.view_count),
			twitch_view_count_raw = EXCLUDED.view_count
		RETURNING id, (xmax = 0) AS inserted
	`

	var id uuid.UUID
	var inserted bool
	err := r.pool.QueryRow(ctx, query,
		clip.ID, clip.TwitchClipID, clip.TwitchClipURL, clip.EmbedURL,
		clip.Title, clip.CreatorName, clip.CreatorID, clip.BroadcasterName,
		clip.BroadcasterID, clip.GameID, clip.GameName, clip.Language,
		clip.ThumbnailURL, clip.Duration, clip.ViewCount, clip.CreatedAt,
		clip.ImportedAt, clip.VoteScore, clip.CommentCount, clip.FavoriteCount,
		clip.IsFeatured, clip.IsNSFW, clip.IsRemoved, clip.IsHidden,
		clip.SubmittedByUserID, clip.SubmittedAt, clip.TwitchVideoID, clip.TwitchVODOffset,
	).Scan(&id, &inserted)
	if err != nil {
		return nil, false, fmt.Errorf("failed to publish automated clip: %w", err)
	}

	published, err := r.GetByTwitchClipID(ctx, clip.TwitchClipID)
	if err != nil {
		return nil, false, err
	}
	return published, inserted, nil
}

// CreateStreamClip inserts a new clip created from a stream into the database
func (r *ClipRepository) CreateStreamClip(ctx context.Context, clip *models.Clip) error {
	normalizeClipSourceFields(clip)
	query := `
		INSERT INTO clips (
			id, twitch_clip_id, twitch_clip_url, embed_url, title,
			creator_name, creator_id, creator_account_id, broadcaster_name, broadcaster_id,
			game_id, game_name, language, thumbnail_url, duration,
			view_count, created_at, imported_at, vote_score, comment_count, favorite_count,
			is_featured, is_nsfw, is_removed, is_hidden,
			submitted_by_user_id, submitted_at,
			source_type, source_platform, source_url, source_id, source_metadata,
			duration_seconds, duration_verified, storage_provider, storage_bucket, storage_key,
			original_filename, mime_type, file_size_bytes,
			stream_source, status, video_url, processed_at, quality, start_time, end_time
		) VALUES (
			$1, $2, $3, $4, $5,
			$6, $7, $8, $9, $10,
			$11, $12, $13, $14, $15,
			$16, $17, $18, $19, $20,
			$21, $22, $23, $24,
			$25, $26, $27,
			$28, $29, $30, $31, $32, $33, $34, $35, $36, $37, $38, $39, $40,
			$41, $42, $43, $44, $45, $46, $47
		)
	`

	_, err := r.pool.Exec(ctx, query,
		clip.ID, clip.TwitchClipID, clip.TwitchClipURL, clip.EmbedURL, clip.Title,
		clip.CreatorName, clip.CreatorID, clip.CreatorAccountID, clip.BroadcasterName, clip.BroadcasterID,
		clip.GameID, clip.GameName, clip.Language, clip.ThumbnailURL, clip.Duration,
		clip.ViewCount, clip.CreatedAt, clip.ImportedAt, clip.VoteScore, clip.CommentCount, clip.FavoriteCount,
		clip.IsFeatured, clip.IsNSFW, clip.IsRemoved, clip.IsHidden,
		clip.SubmittedByUserID, clip.SubmittedAt,
		clip.SourceType, clip.SourcePlatform, clip.SourceURL, clip.SourceID, clip.SourceMetadata,
		clip.DurationSeconds, clip.DurationVerified, clip.StorageProvider, clip.StorageBucket, clip.StorageKey,
		clip.OriginalFilename, clip.MimeType, clip.FileSizeBytes,
		clip.StreamSource, clip.Status, clip.VideoURL, clip.ProcessedAt, clip.Quality, clip.StartTime, clip.EndTime,
	)

	if err != nil {
		return fmt.Errorf("failed to create stream clip: %w", err)
	}

	return nil
}

// GetByTwitchClipID retrieves a clip by its Twitch clip ID
func (r *ClipRepository) GetByTwitchClipID(ctx context.Context, twitchClipID string) (*models.Clip, error) {
	query := fmt.Sprintf(`
		SELECT
			%s
		FROM clips
		WHERE twitch_clip_id = $1
	`, clipSelectColumns)

	var clip models.Clip
	err := scanClip(r.pool.QueryRow(ctx, query, twitchClipID), &clip, false)

	if err != nil {
		return nil, fmt.Errorf("failed to get clip by twitch ID: %w", err)
	}

	return &clip, nil
}

// GetByTwitchClipIDs retrieves multiple clips by their Twitch clip IDs, preserving the input order.
func (r *ClipRepository) GetByTwitchClipIDs(ctx context.Context, twitchClipIDs []string) ([]models.Clip, error) {
	if len(twitchClipIDs) == 0 {
		return nil, nil
	}

	query := fmt.Sprintf(`
		SELECT
			%s
		FROM clips
		WHERE twitch_clip_id = ANY($1)
		  AND is_removed = false
	`, clipSelectColumns)

	rows, err := r.pool.Query(ctx, query, twitchClipIDs)
	if err != nil {
		return nil, fmt.Errorf("failed to get clips by twitch IDs: %w", err)
	}
	defer rows.Close()

	// Build a map for order preservation
	clipMap := make(map[string]models.Clip, len(twitchClipIDs))
	for rows.Next() {
		var clip models.Clip
		err := scanClip(rows, &clip, false)
		if err != nil {
			return nil, fmt.Errorf("failed to scan clip: %w", err)
		}
		clipMap[clip.TwitchClipID] = clip
	}

	// Preserve input order (Twitch returns by view count desc)
	clips := make([]models.Clip, 0, len(clipMap))
	for _, tid := range twitchClipIDs {
		if clip, ok := clipMap[tid]; ok {
			clips = append(clips, clip)
		}
	}

	return clips, nil
}

// UpdateViewCount updates the view count for a clip
func (r *ClipRepository) UpdateViewCount(ctx context.Context, twitchClipID string, viewCount int, videoID *string, vodOffset *int) error {
	query := `
		UPDATE clips
		SET
			previous_view_count = CASE
				WHEN $2 > view_count THEN view_count
				ELSE previous_view_count
			END,
			view_velocity = CASE
				WHEN $2 > view_count THEN
					($2 - view_count)::DOUBLE PRECISION /
					GREATEST(EXTRACT(EPOCH FROM (NOW() - view_count_observed_at)) / 3600.0, 0.25)
				ELSE view_velocity
			END,
			view_count_observed_at = CASE
				WHEN $2 > view_count THEN NOW()
				ELSE view_count_observed_at
			END,
			view_count = GREATEST(view_count, $2),
			twitch_view_count_raw = $2,
			twitch_video_id = $3,
			twitch_vod_offset = $4
		WHERE twitch_clip_id = $1
	`

	_, err := r.pool.Exec(ctx, query, twitchClipID, viewCount, videoID, vodOffset)
	if err != nil {
		return fmt.Errorf("failed to update view count: %w", err)
	}

	return nil
}

// ExistsByTwitchClipID checks if a clip exists by Twitch clip ID
func (r *ClipRepository) ExistsByTwitchClipID(ctx context.Context, twitchClipID string) (bool, error) {
	query := `SELECT EXISTS(SELECT 1 FROM clips WHERE twitch_clip_id = $1)`

	var exists bool
	err := r.pool.QueryRow(ctx, query, twitchClipID).Scan(&exists)
	if err != nil {
		return false, fmt.Errorf("failed to check clip existence: %w", err)
	}

	return exists, nil
}

// ClaimScrapedClip atomically updates a scraped clip to mark it as claimed by a user.
// This method performs a check-and-update operation to prevent race conditions where
// multiple users attempt to claim the same clip simultaneously.
//
// Parameters:
//   - ctx: Context for the database operation
//   - clipID: The UUID of the clip to claim
//   - userID: The UUID of the user claiming the clip
//   - title: Optional custom title to override the clip's current title (can be nil)
//   - isNSFW: Whether the clip should be marked as NSFW
//   - broadcasterName: Optional broadcaster name override (can be nil)
//   - submittedAt: The timestamp when the clip was claimed/submitted
//
// Returns:
//   - error: Returns "clip not found" if clip doesn't exist, or "clip has already been claimed by another user" if already claimed
//
// The WHERE clause (submitted_by_user_id IS NULL) ensures atomicity - the update will only
// succeed if the clip hasn't been claimed yet, preventing duplicate claims.
//
// Example usage:
//
//	err := repo.ClaimScrapedClip(ctx, clipID, userID, &customTitle, false, &broadcasterOverride, time.Now())
//	if err != nil {
//	    // Handle error - clip may not exist or already claimed
//	}
func (r *ClipRepository) ClaimScrapedClip(ctx context.Context, clipID uuid.UUID, userID uuid.UUID, title *string, isNSFW bool, broadcasterName *string, submittedAt time.Time) error {
	query := `
		UPDATE clips
		SET submitted_by_user_id = $2,
		    submitted_at = $3,
		    title = COALESCE($4, title),
		    is_nsfw = $5,
		    broadcaster_name = COALESCE($6, broadcaster_name)
		WHERE id = $1 AND submitted_by_user_id IS NULL
	`

	result, err := r.pool.Exec(ctx, query, clipID, userID, submittedAt, title, isNSFW, broadcasterName)
	if err != nil {
		return fmt.Errorf("failed to claim scraped clip: %w", err)
	}

	rowsAffected := result.RowsAffected()
	if rowsAffected == 0 {
		// Check if clip exists at all
		var exists bool
		checkQuery := `SELECT EXISTS(SELECT 1 FROM clips WHERE id = $1)`
		if checkErr := r.pool.QueryRow(ctx, checkQuery, clipID).Scan(&exists); checkErr != nil {
			return fmt.Errorf("failed to verify clip existence: %w", checkErr)
		}

		if !exists {
			return fmt.Errorf("clip not found")
		}

		// Clip exists but update didn't happen - must be already claimed
		return fmt.Errorf("clip has already been claimed by another user")
	}

	return nil
}

// GetByID retrieves a clip by its ID
func (r *ClipRepository) GetByID(ctx context.Context, id uuid.UUID) (*models.Clip, error) {
	query := fmt.Sprintf(`
		SELECT
			%s
		FROM clips
		WHERE id = $1 AND is_removed = false
	`, clipSelectColumns)

	var clip models.Clip
	err := scanClip(r.pool.QueryRow(ctx, query, id), &clip, false)

	if err != nil {
		return nil, fmt.Errorf("failed to get clip by ID: %w", err)
	}

	return &clip, nil
}

// List retrieves clips with pagination
func (r *ClipRepository) List(ctx context.Context, limit, offset int) ([]models.Clip, error) {
	// Enforce pagination limits
	r.helper.EnforcePaginationLimits(&limit, &offset)

	// Delegate to ListWithFilters with empty filters for reuse and to reduce duplication.
	clips, total, err := r.ListWithFilters(ctx, ClipFilters{Sort: "new"}, limit, offset)
	if err != nil {
		return nil, err
	}
	_ = total // total is not needed for simple list
	return clips, nil
}

// GetRecentClips gets clips from the last N hours
func (r *ClipRepository) GetRecentClips(ctx context.Context, hours int, limit int) ([]models.Clip, error) {
	query := fmt.Sprintf(`
		SELECT
			%s
		FROM clips
		WHERE is_removed = false AND created_at > NOW() - INTERVAL '1 hour' * $1
		ORDER BY view_count DESC, created_at DESC
		LIMIT $2
	`, clipSelectColumns)

	rows, err := r.pool.Query(ctx, query, hours, limit)
	if err != nil {
		return nil, fmt.Errorf("failed to get recent clips: %w", err)
	}
	defer rows.Close()

	var clips []models.Clip
	for rows.Next() {
		var clip models.Clip
		err := scanClip(rows, &clip, false)
		if err != nil {
			return nil, fmt.Errorf("failed to scan clip: %w", err)
		}
		clips = append(clips, clip)
	}

	if err := rows.Err(); err != nil {
		return nil, fmt.Errorf("error iterating clips: %w", err)
	}

	return clips, nil
}

// CountImportedToday counts the number of clips imported today
func (r *ClipRepository) CountImportedToday(ctx context.Context) (int, error) {
	query := `
		SELECT COUNT(*)
		FROM clips
		WHERE imported_at > CURRENT_DATE
	`

	var count int
	err := r.pool.QueryRow(ctx, query).Scan(&count)
	if err != nil {
		return 0, fmt.Errorf("failed to count imported clips: %w", err)
	}

	return count, nil
}

// GetLastSyncTime gets the last time clips were synced
func (r *ClipRepository) GetLastSyncTime(ctx context.Context) (*time.Time, error) {
	query := `
		SELECT MAX(imported_at)
		FROM clips
	`

	var lastSync *time.Time
	err := r.pool.QueryRow(ctx, query).Scan(&lastSync)
	if err != nil {
		return nil, fmt.Errorf("failed to get last sync time: %w", err)
	}

	return lastSync, nil
}

// ClipFilters represents filters for listing clips
type ClipFilters struct {
	RankingGeneration   *uuid.UUID
	RankingPeriod       string
	CategoryID          *uuid.UUID
	GameID              *string
	BroadcasterID       *string
	Tag                 *string
	Tags                []string // Multiple tags with AND/OR logic
	TagsLogic           string   // "and" | "or", default "and"
	ExcludeTags         []string // Exclude clips with any of these tag slugs
	Search              *string
	Language            *string    // Language code (e.g., en, es, fr)
	Timeframe           *string    // hour, day, week, month, year, all
	DateFrom            *string    // ISO 8601 date string for custom date range start
	DateTo              *string    // ISO 8601 date string for custom date range end
	Sort                string     // hot, new, top, rising, discussed, trending
	Top10kStreamers     bool       // Filter clips to only top 10k streamers
	ShowHidden          bool       // If true, include hidden clips (for owners/admins)
	CreatorID           *string    // Filter by creator ID (for creator dashboard)
	SubmittedByUserID   *string    // Filter by submitted_by_user_id (for user profile submissions)
	UserSubmittedOnly   bool       // If true, only show clips with submitted_by_user_id IS NOT NULL
	Cursor              *string    // Cursor for cursor-based pagination (base64 encoded)
	TrendingShuffleSeed *string    // Stateless per-session seed; applied only to automated clips in trending feeds
	SortSnapshot        *time.Time // Evaluation time for the "rising" sort; carried in cursors so pages share one ordering
}

// buildDateFilterClauses adds date range and timeframe filtering clauses
// Note: DateFrom and DateTo are validated before being passed to this function
// to prevent SQL injection. See validateDateFilter in handlers.
func buildDateFilterClauses(filters ClipFilters, whereClauses []string, args []interface{}, argIndex int) ([]string, []interface{}, int) {
	// Add custom date range filter (overrides timeframe if provided)
	if filters.DateFrom != nil && *filters.DateFrom != "" {
		whereClauses = append(whereClauses, fmt.Sprintf("c.created_at >= %s", utils.SQLPlaceholder(argIndex)))
		args = append(args, *filters.DateFrom)
		argIndex++
	}
	if filters.DateTo != nil && *filters.DateTo != "" {
		whereClauses = append(whereClauses, fmt.Sprintf("c.created_at <= %s", utils.SQLPlaceholder(argIndex)))
		args = append(args, *filters.DateTo)
		argIndex++
	}

	// Only apply timeframe if custom date range is not provided
	customDateRangeProvided := hasCustomDateRange(filters)

	if !customDateRangeProvided {
		// Add timeframe filter for top sort
		if filters.Sort == "top" && filters.Timeframe != nil {
			switch *filters.Timeframe {
			case "hour":
				whereClauses = append(whereClauses, "c.created_at > NOW() - INTERVAL '1 hour'")
			case "day":
				whereClauses = append(whereClauses, "c.created_at > NOW() - INTERVAL '1 day'")
			case "week":
				whereClauses = append(whereClauses, "c.created_at > NOW() - INTERVAL '7 days'")
			case "month":
				whereClauses = append(whereClauses, "c.created_at > NOW() - INTERVAL '30 days'")
			case "year":
				whereClauses = append(whereClauses, "c.created_at > NOW() - INTERVAL '365 days'")
			}
		}

		// The rising window (recent clips only) is added with the sort
		// snapshot in ListWithFilters so it stays fixed across pages.

		// Add timeframe for discussed (recent clips only, optional)
		if filters.Sort == "discussed" && filters.Timeframe != nil {
			switch *filters.Timeframe {
			case "hour":
				whereClauses = append(whereClauses, "c.created_at > NOW() - INTERVAL '1 hour'")
			case "day":
				whereClauses = append(whereClauses, "c.created_at > NOW() - INTERVAL '1 day'")
			case "week":
				whereClauses = append(whereClauses, "c.created_at > NOW() - INTERVAL '7 days'")
			case "month":
				whereClauses = append(whereClauses, "c.created_at > NOW() - INTERVAL '30 days'")
			case "year":
				whereClauses = append(whereClauses, "c.created_at > NOW() - INTERVAL '365 days'")
			}
		}
	}

	return whereClauses, args, argIndex
}

// ListWithFilters retrieves clips with filters, sorting, and pagination
func (r *ClipRepository) ListWithFilters(ctx context.Context, filters ClipFilters, limit, offset int) ([]models.Clip, int, error) {
	// Enforce pagination limits
	r.helper.EnforcePaginationLimits(&limit, &offset)

	// Build WHERE clause
	whereClauses := []string{"c.is_removed = false"}

	// Filter hidden clips unless ShowHidden is true
	if !filters.ShowHidden {
		whereClauses = append(whereClauses, "c.is_hidden = false")
	}

	// Filter to only user-submitted clips if UserSubmittedOnly is true
	if filters.UserSubmittedOnly {
		whereClauses = append(whereClauses, "c.submitted_by_user_id IS NOT NULL")
	}

	args := []interface{}{}
	argIndex := 1

	if filters.CategoryID != nil {
		whereClauses = append(whereClauses, fmt.Sprintf(`EXISTS (
			SELECT 1 FROM clip_topics ct
			WHERE ct.topic_id = %s AND ct.clip_id = c.id
		)`, utils.SQLPlaceholder(argIndex)))
		args = append(args, *filters.CategoryID)
		argIndex++
	}

	if filters.GameID != nil {
		whereClauses = append(whereClauses, fmt.Sprintf("c.game_id = %s", utils.SQLPlaceholder(argIndex)))
		args = append(args, *filters.GameID)
		argIndex++
	}

	if filters.BroadcasterID != nil {
		whereClauses = append(whereClauses, fmt.Sprintf("c.broadcaster_id = %s", utils.SQLPlaceholder(argIndex)))
		args = append(args, *filters.BroadcasterID)
		argIndex++
	}

	if filters.CreatorID != nil {
		whereClauses = append(whereClauses, fmt.Sprintf("c.creator_id = %s", utils.SQLPlaceholder(argIndex)))
		args = append(args, *filters.CreatorID)
		argIndex++
	}

	if filters.SubmittedByUserID != nil {
		whereClauses = append(whereClauses, fmt.Sprintf("c.submitted_by_user_id = %s", utils.SQLPlaceholder(argIndex)))
		args = append(args, *filters.SubmittedByUserID)
		argIndex++
	}

	// Apply tag filters — supports single legacy tag and multi-tag AND/OR logic
	if len(filters.Tags) > 0 {
		if filters.TagsLogic == "or" {
			// OR logic: clip must have at least one of the specified tags
			whereClauses = append(whereClauses, fmt.Sprintf(`EXISTS (
				SELECT 1 FROM clip_tags ct
				JOIN tags t ON ct.tag_id = t.id
				WHERE ct.clip_id = c.id AND t.slug = ANY(%s)
				  AND NOT EXISTS (SELECT 1 FROM tag_suppressions s WHERE s.tag_id = t.id)
			)`, utils.SQLPlaceholder(argIndex)))
			args = append(args, filters.Tags)
			argIndex++
		} else {
			// AND logic (default): clip must have ALL specified tags
			whereClauses = append(whereClauses, fmt.Sprintf(`(
				SELECT COUNT(DISTINCT t.slug) FROM clip_tags ct
				JOIN tags t ON ct.tag_id = t.id
				WHERE ct.clip_id = c.id AND t.slug = ANY(%s)
				  AND NOT EXISTS (SELECT 1 FROM tag_suppressions s WHERE s.tag_id = t.id)
			) = %s`, utils.SQLPlaceholder(argIndex), utils.SQLPlaceholder(argIndex+1)))
			args = append(args, filters.Tags, len(filters.Tags))
			argIndex += 2
		}
	} else if filters.Tag != nil {
		whereClauses = append(whereClauses, fmt.Sprintf(`EXISTS (
			SELECT 1 FROM clip_tags ct
			JOIN tags t ON ct.tag_id = t.id
			WHERE ct.clip_id = c.id AND t.slug = %s
			  AND NOT EXISTS (SELECT 1 FROM tag_suppressions s WHERE s.tag_id = t.id)
		)`, utils.SQLPlaceholder(argIndex)))
		args = append(args, *filters.Tag)
		argIndex++
	}

	// Exclude clips with any of the specified tags
	if len(filters.ExcludeTags) > 0 {
		whereClauses = append(whereClauses, fmt.Sprintf(`NOT EXISTS (
			SELECT 1 FROM clip_tags ct
			JOIN tags t ON ct.tag_id = t.id
			WHERE ct.clip_id = c.id AND t.slug = ANY(%s)
			  AND NOT EXISTS (SELECT 1 FROM tag_suppressions s WHERE s.tag_id = t.id)
		)`, utils.SQLPlaceholder(argIndex)))
		args = append(args, filters.ExcludeTags)
		argIndex++
	}

	if filters.Search != nil && *filters.Search != "" {
		whereClauses = append(whereClauses, fmt.Sprintf("c.title ILIKE %s", utils.SQLPlaceholder(argIndex)))
		args = append(args, "%"+*filters.Search+"%")
		argIndex++
	}

	if filters.Language != nil && *filters.Language != "" {
		placeholder := utils.SQLPlaceholder(argIndex)
		whereClauses = append(whereClauses, fmt.Sprintf("(c.language = %s OR c.language = split_part(%s, '-', 1))", placeholder, placeholder))
		args = append(args, *filters.Language)
		argIndex++
	}

	// Filter by top 10k streamers if requested
	if filters.Top10kStreamers {
		whereClauses = append(whereClauses, `EXISTS (
			SELECT 1 FROM top_streamers ts
			WHERE ts.broadcaster_id = c.broadcaster_id
		)`)
	}

	// Add date range and timeframe filtering
	whereClauses, args, argIndex = buildDateFilterClauses(filters, whereClauses, args, argIndex)

	baseTrendingScore := "COALESCE(c.trending_score, calculate_trending_score(c.view_count, c.vote_score, c.comment_count, c.favorite_count, c.created_at))"
	trendingScoreExpression := baseTrendingScore
	fromClause := "clips c"
	if filters.RankingGeneration != nil {
		fromClause = fmt.Sprintf("clips c JOIN engagement_rankings er ON er.clip_id=c.id AND er.generation_id=%s AND er.period=%s", utils.SQLPlaceholder(argIndex), utils.SQLPlaceholder(argIndex+1))
		trendingScoreExpression = "er.score"
		args = append(args, *filters.RankingGeneration, filters.RankingPeriod)
		argIndex += 2
		whereClauses = append(whereClauses, trendingScoreExpression+" > 0")
	}

	if filters.Sort == "trending" && filters.RankingGeneration == nil && filters.TrendingShuffleSeed != nil && *filters.TrendingShuffleSeed != "" {
		seedPlaceholder := utils.SQLPlaceholder(argIndex)
		// Referencing the seed in the WHERE clause also keeps the COUNT query's
		// parameter list valid without calculating a hash during the count.
		whereClauses = append(whereClauses, fmt.Sprintf("CAST(%s AS TEXT) IS NOT NULL", seedPlaceholder))
		args = append(args, *filters.TrendingShuffleSeed)
		argIndex++
		trendingScoreExpression = fmt.Sprintf(`CASE
			WHEN c.submitted_by_user_id IS NULL THEN %s + (
				(('x' || SUBSTR(MD5(c.id::TEXT || ':' || CAST(%s AS TEXT)), 1, 8))::BIT(32)::BIGINT / 4294967295.0) * 0.20
			)
			ELSE %s
		END`, baseTrendingScore, seedPlaceholder, baseTrendingScore)
	}

	var decodedCursor *utils.Cursor
	if filters.Cursor != nil && *filters.Cursor != "" {
		var err error
		decodedCursor, err = utils.DecodeCursor(*filters.Cursor)
		if err != nil {
			return nil, 0, fmt.Errorf("invalid cursor: %w", err)
		}
	}

	hotRank := hotRankExpression("c.vote_score", "c.created_at")
	risingRank, snapshotParam := "", ""
	if filters.Sort == "rising" {
		snapshotPlaceholder := utils.SQLPlaceholder(argIndex)
		if hasCustomDateRange(filters) {
			// Keeps the COUNT query's parameter list valid; the ORDER BY uses
			// the same placeholder.
			whereClauses = append(whereClauses, fmt.Sprintf("CAST(%s AS TIMESTAMP) IS NOT NULL", snapshotPlaceholder))
		} else {
			// Recent clips only, measured from the snapshot so the set of
			// clips does not change between pages of one session.
			whereClauses = append(whereClauses, fmt.Sprintf("c.created_at > CAST(%s AS TIMESTAMP) - INTERVAL '48 hours'", snapshotPlaceholder))
		}
		args = append(args, resolveSortSnapshot(filters, decodedCursor))
		argIndex++
		snapshotParam = "CAST(" + snapshotPlaceholder + " AS TIMESTAMP)"
		risingRank = risingRankExpression(risingBaseExpression, "c.created_at", snapshotParam)
	}

	// Add cursor-based filtering if cursor is provided
	if decodedCursor != nil {
		cursor := decodedCursor

		// Validate that cursor sort key matches requested sort
		if cursor.SortKey != filters.Sort {
			return nil, 0, fmt.Errorf("cursor sort key %q does not match requested sort %q", cursor.SortKey, filters.Sort)
		}
		if filters.Sort == "trending" && filters.TrendingShuffleSeed != nil && cursor.ShuffleSeed != *filters.TrendingShuffleSeed {
			return nil, 0, fmt.Errorf("cursor shuffle seed does not match requested feed session")
		}

		// Add cursor WHERE clause based on sort type
		// For DESC sorts: WHERE (sort_field < cursor_value) OR (sort_field = cursor_value AND id < cursor_id)
		// This ensures stable pagination even with duplicate sort values
		cursorTimestamp := utils.CursorTime(cursor.CreatedAt)

		switch filters.Sort {
		case "trending":
			if filters.RankingGeneration != nil {
				whereClauses = append(whereClauses, fmt.Sprintf("(%s < %s OR (%s = %s AND c.id < %s))", trendingScoreExpression, utils.SQLPlaceholder(argIndex), trendingScoreExpression, utils.SQLPlaceholder(argIndex+1), utils.SQLPlaceholder(argIndex+2)))
				args = append(args, cursor.SortValue, cursor.SortValue, cursor.ClipID)
				argIndex += 3
				break
			}
			whereClauses = append(whereClauses, fmt.Sprintf(
				"(%s < %s OR (%s = %s AND (c.created_at < %s OR (c.created_at = %s AND c.id < %s))))",
				trendingScoreExpression, utils.SQLPlaceholder(argIndex), trendingScoreExpression, utils.SQLPlaceholder(argIndex+1),
				utils.SQLPlaceholder(argIndex+2), utils.SQLPlaceholder(argIndex+3), utils.SQLPlaceholder(argIndex+4)))
			args = append(args, cursor.SortValue, cursor.SortValue, cursorTimestamp, cursorTimestamp, cursor.ClipID)
			argIndex += 5
		case "popular":
			whereClauses = append(whereClauses, fmt.Sprintf(
				"(COALESCE(c.popularity_index, c.engagement_count, (c.view_count + c.vote_score * 2 + c.comment_count * 3 + c.favorite_count * 2)) < %s OR (COALESCE(c.popularity_index, c.engagement_count, (c.view_count + c.vote_score * 2 + c.comment_count * 3 + c.favorite_count * 2)) = %s AND (c.created_at < %s OR (c.created_at = %s AND c.id < %s))))",
				utils.SQLPlaceholder(argIndex), utils.SQLPlaceholder(argIndex+1), utils.SQLPlaceholder(argIndex+2), utils.SQLPlaceholder(argIndex+3), utils.SQLPlaceholder(argIndex+4)))
			args = append(args, cursor.SortValue, cursor.SortValue, cursorTimestamp, cursorTimestamp, cursor.ClipID)
			argIndex += 5
		case "new":
			// Must use the same expression as the "new" ORDER BY so pages neither
			// skip nor repeat clips whose submitted_at differs from created_at.
			newSortTime := NewSortCursorTime(cursor.SortValue)
			whereClauses = append(whereClauses, fmt.Sprintf(
				"(%s < %s OR (%s = %s AND c.id < %s))",
				newSortExpression, utils.SQLPlaceholder(argIndex), newSortExpression, utils.SQLPlaceholder(argIndex+1), utils.SQLPlaceholder(argIndex+2)))
			args = append(args, newSortTime, newSortTime, cursor.ClipID)
			argIndex += 3
		case "top":
			whereClauses = append(whereClauses, fmt.Sprintf(
				"(c.vote_score < %s OR (c.vote_score = %s AND (c.created_at < %s OR (c.created_at = %s AND c.id < %s))))",
				utils.SQLPlaceholder(argIndex), utils.SQLPlaceholder(argIndex+1), utils.SQLPlaceholder(argIndex+2), utils.SQLPlaceholder(argIndex+3), utils.SQLPlaceholder(argIndex+4)))
			args = append(args, cursor.SortValue, cursor.SortValue, cursorTimestamp, cursorTimestamp, cursor.ClipID)
			argIndex += 5
		case "discussed":
			whereClauses = append(whereClauses, fmt.Sprintf(
				"(c.comment_count < %s OR (c.comment_count = %s AND (c.created_at < %s OR (c.created_at = %s AND c.id < %s))))",
				utils.SQLPlaceholder(argIndex), utils.SQLPlaceholder(argIndex+1), utils.SQLPlaceholder(argIndex+2), utils.SQLPlaceholder(argIndex+3), utils.SQLPlaceholder(argIndex+4)))
			args = append(args, cursor.SortValue, cursor.SortValue, cursorTimestamp, cursorTimestamp, cursor.ClipID)
			argIndex += 5
		case "hot", "rising":
			if cursor.Snapshot == 0 {
				// Cursor issued before ranked cursors existed: it only carries
				// created_at, so keep its original created_at-based boundary.
				whereClauses = append(whereClauses, fmt.Sprintf(
					"(c.created_at < %s OR (c.created_at = %s AND c.id < %s))",
					utils.SQLPlaceholder(argIndex), utils.SQLPlaceholder(argIndex+1), utils.SQLPlaceholder(argIndex+2)))
				args = append(args, cursorTimestamp, cursorTimestamp, cursor.ClipID)
				argIndex += 3
				break
			}
			// The cursor carries the last clip's score inputs, so the boundary
			// is computed with the same SQL expression as the ORDER BY and the
			// last clip compares exactly equal to it.
			scoreParam := "CAST(" + utils.SQLPlaceholder(argIndex) + " AS INTEGER)"
			createdParam := "CAST(" + utils.SQLPlaceholder(argIndex+1) + " AS TIMESTAMP)"
			idParam := "CAST(" + utils.SQLPlaceholder(argIndex+2) + " AS UUID)"
			rowRank, cursorRank := hotRank, hotRankExpression(scoreParam, createdParam)
			if filters.Sort == "rising" {
				rowRank = risingRank
				cursorRank = risingRankExpression(scoreParam, createdParam, snapshotParam)
			}
			whereClauses = append(whereClauses, fmt.Sprintf(
				"(%s, c.created_at, c.id) < (%s, %s, %s)", rowRank, cursorRank, createdParam, idParam))
			args = append(args, int(cursor.SortValue), cursorTimestamp, cursor.ClipID)
			argIndex += 3
		default:
			// Default to hot score behavior
			whereClauses = append(whereClauses, fmt.Sprintf(
				"(c.created_at < %s OR (c.created_at = %s AND c.id < %s))",
				utils.SQLPlaceholder(argIndex), utils.SQLPlaceholder(argIndex+1), utils.SQLPlaceholder(argIndex+2)))
			args = append(args, cursorTimestamp, cursorTimestamp, cursor.ClipID)
			argIndex += 3
		}
	}

	whereClause := "WHERE " + whereClauses[0]
	for i := 1; i < len(whereClauses); i++ {
		whereClause += " AND " + whereClauses[i]
	}

	// Build ORDER BY clause
	var orderBy string
	switch filters.Sort {
	case "hot":
		orderBy = "ORDER BY " + hotRank + " DESC, c.created_at DESC, c.id DESC"
	case "new":
		orderBy = "ORDER BY " + newSortExpression + " DESC, c.id DESC"
	case "top":
		orderBy = "ORDER BY c.vote_score DESC, c.created_at DESC, c.id DESC"
	case "trending":
		orderBy = "ORDER BY " + trendingScoreExpression + " DESC, c.created_at DESC, c.id DESC"
		if filters.RankingGeneration != nil {
			orderBy = "ORDER BY " + trendingScoreExpression + " DESC,c.id DESC"
		}
	case "popular":
		// Popular: uses pre-calculated popularity_index (total engagement) with fallback
		orderBy = "ORDER BY COALESCE(c.popularity_index, c.engagement_count, (c.view_count + c.vote_score * 2 + c.comment_count * 3 + c.favorite_count * 2)) DESC, c.created_at DESC, c.id DESC"
	case "rising":
		// Rising: recent clips with high velocity (view_count + vote_score combined with recency)
		orderBy = "ORDER BY " + risingRank + " DESC, c.created_at DESC, c.id DESC"
	case "discussed":
		// Discussed: clips with most comments, breaking ties by creation date
		orderBy = "ORDER BY c.comment_count DESC, c.created_at DESC, c.id DESC"
	default:
		orderBy = "ORDER BY " + hotRank + " DESC, c.created_at DESC, c.id DESC"
	}

	// Count query
	countQuery := fmt.Sprintf("SELECT COUNT(*) FROM %s %s", fromClause, whereClause)
	var total int
	err := r.pool.QueryRow(ctx, countQuery, args...).Scan(&total)
	if err != nil {
		return nil, 0, fmt.Errorf("failed to count clips: %w", err)
	}

	// Main query
	args = append(args, limit, offset)
	query := fmt.Sprintf(`
		SELECT
			%s,
			%s AS trending_score, c.hot_score, c.popularity_index, c.engagement_count
		FROM %s
		%s
		%s
		LIMIT %s OFFSET %s
	`, clipSelectColumns, trendingScoreExpression, fromClause, whereClause, orderBy, utils.SQLPlaceholder(argIndex), utils.SQLPlaceholder(argIndex+1))

	rows, err := r.pool.Query(ctx, query, args...)
	if err != nil {
		return nil, 0, fmt.Errorf("failed to list clips: %w", err)
	}
	defer rows.Close()

	var clips []models.Clip
	for rows.Next() {
		var clip models.Clip
		err := scanClip(rows, &clip, true)
		if err != nil {
			return nil, 0, fmt.Errorf("failed to scan clip: %w", err)
		}
		clips = append(clips, clip)
	}

	if err := rows.Err(); err != nil {
		return nil, 0, fmt.Errorf("error iterating clips: %w", err)
	}

	return clips, total, nil
}

// ListScrapedClipsWithFilters retrieves only scraped clips (submitted_by_user_id IS NULL) with filters, sorting, and pagination
func (r *ClipRepository) ListScrapedClipsWithFilters(ctx context.Context, filters ClipFilters, limit, offset int) ([]models.Clip, int, error) {
	// Build WHERE clause - start with scraped clips filter
	whereClauses := []string{"c.is_removed = false", "c.submitted_by_user_id IS NULL"}

	// Filter hidden clips unless ShowHidden is true
	if !filters.ShowHidden {
		whereClauses = append(whereClauses, "c.is_hidden = false")
	}

	args := []interface{}{}
	argIndex := 1

	if filters.GameID != nil {
		whereClauses = append(whereClauses, fmt.Sprintf("c.game_id = %s", utils.SQLPlaceholder(argIndex)))
		args = append(args, *filters.GameID)
		argIndex++
	}

	if filters.BroadcasterID != nil {
		whereClauses = append(whereClauses, fmt.Sprintf("c.broadcaster_id = %s", utils.SQLPlaceholder(argIndex)))
		args = append(args, *filters.BroadcasterID)
		argIndex++
	}

	if filters.CreatorID != nil {
		whereClauses = append(whereClauses, fmt.Sprintf("c.creator_id = %s", utils.SQLPlaceholder(argIndex)))
		args = append(args, *filters.CreatorID)
		argIndex++
	}

	// Note: SubmittedByUserID filter is intentionally not applied here since this method
	// retrieves only scraped clips (submitted_by_user_id IS NULL). Use ListWithFilters instead.

	// Apply tag filters — supports single legacy tag and multi-tag AND/OR logic
	if len(filters.Tags) > 0 {
		if filters.TagsLogic == "or" {
			whereClauses = append(whereClauses, fmt.Sprintf(`EXISTS (
				SELECT 1 FROM clip_tags ct
				JOIN tags t ON ct.tag_id = t.id
				WHERE ct.clip_id = c.id AND t.slug = ANY(%s)
				  AND NOT EXISTS (SELECT 1 FROM tag_suppressions s WHERE s.tag_id = t.id)
			)`, utils.SQLPlaceholder(argIndex)))
			args = append(args, filters.Tags)
			argIndex++
		} else {
			whereClauses = append(whereClauses, fmt.Sprintf(`(
				SELECT COUNT(DISTINCT t.slug) FROM clip_tags ct
				JOIN tags t ON ct.tag_id = t.id
				WHERE ct.clip_id = c.id AND t.slug = ANY(%s)
				  AND NOT EXISTS (SELECT 1 FROM tag_suppressions s WHERE s.tag_id = t.id)
			) = %s`, utils.SQLPlaceholder(argIndex), utils.SQLPlaceholder(argIndex+1)))
			args = append(args, filters.Tags, len(filters.Tags))
			argIndex += 2
		}
	} else if filters.Tag != nil {
		whereClauses = append(whereClauses, fmt.Sprintf(`EXISTS (
			SELECT 1 FROM clip_tags ct
			JOIN tags t ON ct.tag_id = t.id
			WHERE ct.clip_id = c.id AND t.slug = %s
			  AND NOT EXISTS (SELECT 1 FROM tag_suppressions s WHERE s.tag_id = t.id)
		)`, utils.SQLPlaceholder(argIndex)))
		args = append(args, *filters.Tag)
		argIndex++
	}

	// Exclude clips with any of the specified tags
	if len(filters.ExcludeTags) > 0 {
		whereClauses = append(whereClauses, fmt.Sprintf(`NOT EXISTS (
			SELECT 1 FROM clip_tags ct
			JOIN tags t ON ct.tag_id = t.id
			WHERE ct.clip_id = c.id AND t.slug = ANY(%s)
			  AND NOT EXISTS (SELECT 1 FROM tag_suppressions s WHERE s.tag_id = t.id)
		)`, utils.SQLPlaceholder(argIndex)))
		args = append(args, filters.ExcludeTags)
		argIndex++
	}

	if filters.Search != nil && *filters.Search != "" {
		whereClauses = append(whereClauses, fmt.Sprintf("c.title ILIKE %s", utils.SQLPlaceholder(argIndex)))
		args = append(args, "%"+*filters.Search+"%")
		argIndex++
	}

	if filters.Language != nil && *filters.Language != "" {
		placeholder := utils.SQLPlaceholder(argIndex)
		whereClauses = append(whereClauses, fmt.Sprintf("(c.language = %s OR c.language = split_part(%s, '-', 1) OR c.language IS NULL OR c.language = '')", placeholder, placeholder))
		args = append(args, *filters.Language)
		argIndex++
	}

	// Filter by top 10k streamers if requested
	if filters.Top10kStreamers {
		whereClauses = append(whereClauses, `EXISTS (
			SELECT 1 FROM top_streamers ts
			WHERE ts.broadcaster_id = c.broadcaster_id
		)`)
	}

	// Add date range and timeframe filtering
	whereClauses, args, argIndex = buildDateFilterClauses(filters, whereClauses, args, argIndex)
	if filters.Sort == "rising" && !hasCustomDateRange(filters) {
		// Rising covers recent clips only. This list pages by offset and has
		// no session snapshot, so the window is measured from NOW().
		whereClauses = append(whereClauses, "c.created_at > NOW() - INTERVAL '48 hours'")
	}

	whereClause := "WHERE " + whereClauses[0]
	for i := 1; i < len(whereClauses); i++ {
		whereClause += " AND " + whereClauses[i]
	}

	// Build ORDER BY clause
	var orderBy string
	switch filters.Sort {
	case "hot":
		orderBy = "ORDER BY calculate_hot_score(c.vote_score, c.created_at) DESC, c.id DESC"
	case "new":
		orderBy = "ORDER BY c.created_at DESC, c.id DESC"
	case "top":
		orderBy = "ORDER BY c.vote_score DESC, c.created_at DESC, c.id DESC"
	case "views":
		orderBy = "ORDER BY c.view_count DESC, c.created_at DESC, c.id DESC"
	case "trending":
		// Similar to rising but with higher view count weight
		orderBy = "ORDER BY (c.view_count / 10 + c.vote_score) * (1 + 1.0 / (EXTRACT(EPOCH FROM (NOW() - c.created_at)) / 3600.0 + 2)) DESC, c.id DESC"
	case "rising":
		// Rising: recent clips with high velocity (view_count + vote_score combined with recency)
		orderBy = "ORDER BY (c.vote_score + (c.view_count / 100)) * (1 + 1.0 / (EXTRACT(EPOCH FROM (NOW() - c.created_at)) / 3600.0 + 2)) DESC, c.id DESC"
	case "discussed":
		// Discussed: clips with most comments, breaking ties by creation date
		orderBy = "ORDER BY c.comment_count DESC, c.created_at DESC, c.id DESC"
	default:
		orderBy = "ORDER BY c.created_at DESC, c.id DESC"
	}

	// Count query
	countQuery := fmt.Sprintf("SELECT COUNT(*) FROM clips c %s", whereClause)
	var total int
	err := r.pool.QueryRow(ctx, countQuery, args...).Scan(&total)
	if err != nil {
		return nil, 0, fmt.Errorf("failed to count scraped clips: %w", err)
	}

	// Main query
	args = append(args, limit, offset)
	query := fmt.Sprintf(`
		SELECT
			%s
		FROM clips c
		%s
		%s
		LIMIT %s OFFSET %s
	`, clipSelectColumns, whereClause, orderBy, utils.SQLPlaceholder(argIndex), utils.SQLPlaceholder(argIndex+1))

	rows, err := r.pool.Query(ctx, query, args...)
	if err != nil {
		return nil, 0, fmt.Errorf("failed to query scraped clips: %w", err)
	}
	defer rows.Close()

	var clips []models.Clip
	for rows.Next() {
		var clip models.Clip
		err := scanClip(rows, &clip, false)
		if err != nil {
			return nil, 0, fmt.Errorf("failed to scan scraped clip: %w", err)
		}
		clips = append(clips, clip)
	}

	if err := rows.Err(); err != nil {
		return nil, 0, fmt.Errorf("error iterating scraped clips: %w", err)
	}

	return clips, total, nil
}

// IncrementViewCount atomically increments the view count for a clip and returns the new count
func (r *ClipRepository) AddViewCount(ctx context.Context, clipID uuid.UUID, views int64) (int64, error) {
	query := `
		UPDATE clips
		SET view_count = view_count + $2
		WHERE id = $1
		RETURNING view_count
	`

	var newViewCount int64
	err := r.pool.QueryRow(ctx, query, clipID, views).Scan(&newViewCount)
	if err != nil {
		return 0, fmt.Errorf("failed to increment view count: %w", err)
	}

	return newViewCount, nil
}

// UpdateVoteScore increments the vote_score by the provided delta and returns the new score
func (r *ClipRepository) UpdateVoteScore(ctx context.Context, clipID uuid.UUID, delta int64) (int64, error) {
	query := `
		UPDATE clips
		SET vote_score = vote_score + $2
		WHERE id = $1
		RETURNING vote_score
	`

	var newScore int64
	err := r.pool.QueryRow(ctx, query, clipID, delta).Scan(&newScore)
	if err != nil {
		return 0, fmt.Errorf("failed to update vote score: %w", err)
	}

	return newScore, nil
}

// Update updates a clip (for admin operations)
func (r *ClipRepository) Update(ctx context.Context, clipID uuid.UUID, updates map[string]interface{}) error {
	if len(updates) == 0 {
		return nil
	}

	// Build dynamic update query
	setClauses := []string{}
	args := []interface{}{}
	argIndex := 1

	for field, value := range updates {
		setClauses = append(setClauses, fmt.Sprintf("%s = %s", field, utils.SQLPlaceholder(argIndex)))
		args = append(args, value)
		argIndex++
	}

	args = append(args, clipID)
	setClause := setClauses[0]
	if len(setClauses) > 1 {
		for i := 1; i < len(setClauses); i++ {
			setClause += ", " + setClauses[i]
		}
	}
	query := fmt.Sprintf("UPDATE clips SET %s WHERE id = %s", setClause, utils.SQLPlaceholder(argIndex))

	_, err := r.pool.Exec(ctx, query, args...)
	if err != nil {
		return fmt.Errorf("failed to update clip: %w", err)
	}

	return nil
}

// SoftDelete marks a clip as removed
func (r *ClipRepository) SoftDelete(ctx context.Context, clipID uuid.UUID, reason string) error {
	query := `
		UPDATE clips
		SET is_removed = true, removed_reason = $2
		WHERE id = $1
	`

	_, err := r.pool.Exec(ctx, query, clipID, reason)
	if err != nil {
		return fmt.Errorf("failed to soft delete clip: %w", err)
	}

	return nil
}

// Delete removes a clip record permanently. Accepts either uuid.UUID or string identifiers.
func (r *ClipRepository) Delete(ctx context.Context, clipID interface{}) error {
	var id uuid.UUID

	switch v := clipID.(type) {
	case uuid.UUID:
		id = v
	case string:
		parsed, err := uuid.Parse(v)
		if err != nil {
			return fmt.Errorf("invalid clip id: %w", err)
		}
		id = parsed
	default:
		return fmt.Errorf("unsupported clip id type %T", v)
	}

	if _, err := r.pool.Exec(ctx, "DELETE FROM clips WHERE id = $1", id); err != nil {
		return fmt.Errorf("failed to delete clip: %w", err)
	}

	return nil
}

// GetRelated finds related clips based on game, broadcaster, and tags
func (r *ClipRepository) GetRelated(ctx context.Context, clipID uuid.UUID, limit int) ([]models.Clip, error) {
	query := `
		WITH current_clip AS (
			SELECT game_id, broadcaster_id
			FROM clips
			WHERE id = $1
		),
		current_tags AS (
			SELECT tag_id
			FROM clip_tags
			WHERE clip_id = $1
		),
		candidates AS (
			(
				SELECT c.id
				FROM clips c
				WHERE c.game_id = (SELECT game_id FROM current_clip)
					AND c.id != $1 AND c.is_removed = false
				ORDER BY c.vote_score DESC
				LIMIT 200
			)
			UNION
			(
				SELECT c.id
				FROM clips c
				WHERE c.broadcaster_id = (SELECT broadcaster_id FROM current_clip)
					AND c.id != $1 AND c.is_removed = false
				ORDER BY c.vote_score DESC
				LIMIT 200
			)
			UNION
			(
				SELECT c.id
				FROM clip_tags ct
				JOIN clips c ON c.id = ct.clip_id
				WHERE ct.tag_id IN (SELECT tag_id FROM current_tags)
					AND c.id != $1 AND c.is_removed = false
				ORDER BY c.vote_score DESC
				LIMIT 200
			)
		)
		SELECT
			c.id, c.twitch_clip_id, c.twitch_clip_url, c.embed_url, c.title,
			c.creator_name, c.creator_id, c.broadcaster_name, c.broadcaster_id,
			c.game_id, c.game_name, c.language, c.thumbnail_url, c.duration,
			c.view_count, c.created_at, c.imported_at, c.vote_score, c.comment_count,
			c.favorite_count, c.is_featured, c.is_nsfw, c.is_removed, c.removed_reason,
			(
				CASE WHEN c.game_id = (SELECT game_id FROM current_clip) THEN 3 ELSE 0 END +
				CASE WHEN c.broadcaster_id = (SELECT broadcaster_id FROM current_clip) THEN 2 ELSE 0 END +
				COALESCE((
					SELECT COUNT(*)
					FROM clip_tags ct
					WHERE ct.clip_id = c.id AND ct.tag_id IN (SELECT tag_id FROM current_tags)
				), 0)
			) as relevance_score
		FROM clips c
		WHERE c.id IN (SELECT id FROM candidates)
		ORDER BY relevance_score DESC, c.vote_score DESC
		LIMIT $2
	`

	rows, err := r.pool.Query(ctx, query, clipID, limit)
	if err != nil {
		return nil, fmt.Errorf("failed to get related clips: %w", err)
	}
	defer rows.Close()

	var clips []models.Clip
	for rows.Next() {
		var clip models.Clip
		var relevanceScore int
		err := rows.Scan(
			&clip.ID, &clip.TwitchClipID, &clip.TwitchClipURL, &clip.EmbedURL,
			&clip.Title, &clip.CreatorName, &clip.CreatorID, &clip.BroadcasterName,
			&clip.BroadcasterID, &clip.GameID, &clip.GameName, &clip.Language,
			&clip.ThumbnailURL, &clip.Duration, &clip.ViewCount, &clip.CreatedAt,
			&clip.ImportedAt, &clip.VoteScore, &clip.CommentCount, &clip.FavoriteCount,
			&clip.IsFeatured, &clip.IsNSFW, &clip.IsRemoved, &clip.RemovedReason,
			&relevanceScore,
		)
		if err != nil {
			return nil, fmt.Errorf("failed to scan related clip: %w", err)
		}
		clips = append(clips, clip)
	}

	if err := rows.Err(); err != nil {
		return nil, fmt.Errorf("error iterating related clips: %w", err)
	}

	return clips, nil
}

// RemoveClip marks a clip as removed with a reason
func (r *ClipRepository) RemoveClip(ctx context.Context, clipID uuid.UUID, reason *string) error {
	query := `
		UPDATE clips
		SET is_removed = true, removed_reason = $2
		WHERE id = $1
	`

	_, err := r.pool.Exec(ctx, query, clipID, reason)
	return err
}

// RefreshHotScores refreshes the materialized view for hot clips
// This should be called periodically to update hot scores for discovery lists
func (r *ClipRepository) RefreshHotScores(ctx context.Context) error {
	if r.rawPool != nil {
		conn, err := r.rawPool.Acquire(ctx)
		if err != nil {
			return fmt.Errorf("acquiring hot score connection: %w", err)
		}
		defer conn.Release()
		var locked bool
		if err := conn.QueryRow(ctx, `SELECT pg_try_advisory_lock(hashtext('clpr:hot_score'))`).Scan(&locked); err != nil {
			return fmt.Errorf("acquiring hot score advisory lock: %w", err)
		}
		if !locked {
			return ErrSchedulerLockUnavailable
		}
		defer func() {
			_, _ = conn.Exec(context.Background(), `SELECT pg_advisory_unlock(hashtext('clpr:hot_score'))`)
		}()
		// The refresh rebuilds the whole view, so it gets the background
		// budget instead of the request pool default.
		err = RunWithBackgroundBudget(ctx, conn, func(tx pgx.Tx) error {
			_, execErr := tx.Exec(ctx, fmt.Sprintf("REFRESH MATERIALIZED VIEW CONCURRENTLY %s", HotClipsMaterializedView))
			return execErr
		})
		if err != nil {
			return fmt.Errorf("failed to refresh hot scores: %w", err)
		}
		return nil
	}
	// Note: HotClipsMaterializedView is a compile-time constant, not user input,
	// so this is safe from SQL injection. PostgreSQL does not support parameterized
	// table/view names in DDL statements like REFRESH MATERIALIZED VIEW.
	query := fmt.Sprintf("REFRESH MATERIALIZED VIEW CONCURRENTLY %s", HotClipsMaterializedView)

	_, err := r.pool.Exec(ctx, query)
	if err != nil {
		return fmt.Errorf("failed to refresh hot scores: %w", err)
	}

	return nil
}

// UpsertTopStreamer inserts or updates a top streamer record
func (r *ClipRepository) UpsertTopStreamer(ctx context.Context, broadcasterID, broadcasterName string, rank int, followerCount, viewCount int64) error {
	query := `
		INSERT INTO top_streamers (broadcaster_id, broadcaster_name, rank, follower_count, view_count, last_updated)
		VALUES ($1, $2, $3, $4, $5, NOW())
		ON CONFLICT (broadcaster_id)
		DO UPDATE SET
			broadcaster_name = EXCLUDED.broadcaster_name,
			rank = EXCLUDED.rank,
			follower_count = EXCLUDED.follower_count,
			view_count = EXCLUDED.view_count,
			last_updated = NOW()
	`

	_, err := r.pool.Exec(ctx, query, broadcasterID, broadcasterName, rank, followerCount, viewCount)
	if err != nil {
		return fmt.Errorf("failed to upsert top streamer: %w", err)
	}

	return nil
}

// ClearTopStreamers clears all top streamer records (useful before bulk insert)
func (r *ClipRepository) ClearTopStreamers(ctx context.Context) error {
	query := `TRUNCATE TABLE top_streamers`

	_, err := r.pool.Exec(ctx, query)
	if err != nil {
		return fmt.Errorf("failed to clear top streamers: %w", err)
	}

	return nil
}

// GetTopStreamersCount returns the count of top streamers in the database
func (r *ClipRepository) GetTopStreamersCount(ctx context.Context) (int, error) {
	query := `SELECT COUNT(*) FROM top_streamers`

	var count int
	err := r.pool.QueryRow(ctx, query).Scan(&count)
	if err != nil {
		return 0, fmt.Errorf("failed to count top streamers: %w", err)
	}

	return count, nil
}

// IsTopStreamer checks if a broadcaster is in the top streamers list
func (r *ClipRepository) IsTopStreamer(ctx context.Context, broadcasterID string) (bool, error) {
	query := `SELECT EXISTS(SELECT 1 FROM top_streamers WHERE broadcaster_id = $1)`

	var exists bool
	err := r.pool.QueryRow(ctx, query, broadcasterID).Scan(&exists)
	if err != nil {
		return false, fmt.Errorf("failed to check top streamer status: %w", err)
	}

	return exists, nil
}

// GetByIDs retrieves clips by their IDs, maintaining the order of the provided IDs
func (r *ClipRepository) GetByIDs(ctx context.Context, clipIDs []uuid.UUID) ([]models.Clip, error) {
	if len(clipIDs) == 0 {
		return []models.Clip{}, nil
	}

	query := fmt.Sprintf(`
		SELECT
			%s
		FROM clips
		WHERE id = ANY($1)
	`, clipSelectColumns)

	rows, err := r.pool.Query(ctx, query, clipIDs)
	if err != nil {
		return nil, fmt.Errorf("failed to query clips by IDs: %w", err)
	}
	defer rows.Close()

	// Create a map to store clips by ID
	clipMap := make(map[uuid.UUID]models.Clip)
	for rows.Next() {
		var clip models.Clip
		if err := scanClip(rows, &clip, false); err != nil {
			return nil, fmt.Errorf("failed to scan clip: %w", err)
		}
		clipMap[clip.ID] = clip
	}

	if err := rows.Err(); err != nil {
		return nil, fmt.Errorf("error iterating clips: %w", err)
	}

	// Maintain the order of the provided IDs
	clips := make([]models.Clip, 0, len(clipIDs))
	for _, id := range clipIDs {
		if clip, ok := clipMap[id]; ok {
			clips = append(clips, clip)
		}
	}

	return clips, nil
}

// ListForSitemap retrieves all non-removed clips with minimal info for sitemap generation
// Limits to 10,000 clips to keep sitemap size manageable (Google's recommended limit is 50,000 URLs).
// For sites with more clips, consider implementing a sitemap index with multiple sitemap files.
// Returns clips ordered by creation date (newest first).
func (r *ClipRepository) ListForSitemap(ctx context.Context) ([]models.Clip, error) {
	query := `
		SELECT id, created_at
		FROM clips
		WHERE is_removed = false AND is_hidden = false AND COALESCE(dmca_removed, false) = false
		ORDER BY created_at DESC
		LIMIT 10000
	`

	rows, err := r.pool.Query(ctx, query)
	if err != nil {
		return nil, fmt.Errorf("failed to list clips for sitemap: %w", err)
	}
	defer rows.Close()

	var clips []models.Clip
	for rows.Next() {
		var clip models.Clip
		if err := rows.Scan(&clip.ID, &clip.CreatedAt); err != nil {
			return nil, fmt.Errorf("failed to scan clip: %w", err)
		}
		clips = append(clips, clip)
	}

	if err := rows.Err(); err != nil {
		return nil, fmt.Errorf("error iterating clips: %w", err)
	}

	return clips, nil
}

// ListClipsByBroadcaster retrieves the visible clips for a specific broadcaster with pagination and sorting.
// Automatically imported and user-submitted clips are both listed, so the total matches the broadcaster's clip count.
func (r *ClipRepository) ListClipsByBroadcaster(ctx context.Context, broadcasterID, sort string, limit, offset int) ([]models.Clip, int, error) {
	// Get total count
	countQuery := `
		SELECT COUNT(*)
		FROM clips
		WHERE broadcaster_id = $1 AND is_removed = false AND is_hidden = false AND COALESCE(dmca_removed, false) = false
	`
	var total int
	if err := r.pool.QueryRow(ctx, countQuery, broadcasterID).Scan(&total); err != nil {
		return nil, 0, fmt.Errorf("failed to count broadcaster clips: %w", err)
	}

	// Build order by clause based on sort parameter
	orderBy := "created_at DESC" // default: recent
	switch sort {
	case "popular":
		orderBy = "vote_score DESC, created_at DESC"
	case "trending":
		// Sort by popularity with recency tiebreaker (not true trending/hot score)
		orderBy = "vote_score DESC, view_count DESC, created_at DESC"
	}

	// Get clips
	query := fmt.Sprintf(`
		SELECT
			%s
		FROM clips
		WHERE broadcaster_id = $1 AND is_removed = false AND is_hidden = false AND COALESCE(dmca_removed, false) = false
		ORDER BY %s
		LIMIT $2 OFFSET $3
	`, clipSelectColumns, orderBy)

	rows, err := r.pool.Query(ctx, query, broadcasterID, limit, offset)
	if err != nil {
		return nil, 0, fmt.Errorf("failed to list broadcaster clips: %w", err)
	}
	defer rows.Close()

	var clips []models.Clip
	for rows.Next() {
		var clip models.Clip
		if err := scanClip(rows, &clip, false); err != nil {
			return nil, 0, fmt.Errorf("failed to scan clip: %w", err)
		}
		clips = append(clips, clip)
	}

	if err := rows.Err(); err != nil {
		return nil, 0, fmt.Errorf("error iterating clips: %w", err)
	}

	return clips, total, nil
}

// UpdateMetadata updates the title of a clip
func (r *ClipRepository) UpdateMetadata(ctx context.Context, clipID uuid.UUID, title *string) error {
	if title == nil {
		return nil
	}
	_, err := r.pool.Exec(ctx, `UPDATE clips SET title = $2, title_source = 'user' WHERE id = $1`, clipID, *title)
	if err != nil {
		return fmt.Errorf("failed to update clip metadata: %w", err)
	}
	return nil
}

// UpdateVisibility updates the visibility status of a clip
// ErrClipDMCARemoved is returned when an un-hide is refused because the clip was removed for a DMCA takedown.
var ErrClipDMCARemoved = errors.New("clip was removed for a DMCA takedown")

func (r *ClipRepository) UpdateVisibility(ctx context.Context, clipID uuid.UUID, isHidden bool) error {
	// A DMCA-removed clip can be hidden again but never shown again from here.
	query := `
UPDATE clips
SET is_hidden = $2
WHERE id = $1
  AND ($2 OR COALESCE(dmca_removed, false) = false)
`

	tag, err := r.pool.Exec(ctx, query, clipID, isHidden)
	if err != nil {
		return fmt.Errorf("failed to update clip visibility: %w", err)
	}
	if !isHidden && tag.RowsAffected() == 0 {
		return ErrClipDMCARemoved
	}

	return nil
}

// AddTagBySlug inserts a row into clip_tags by resolving tag slug to tag ID.
// Uses ON CONFLICT DO NOTHING to make the operation idempotent — if the clip
// already has the tag, the insert is silently skipped.
func (r *ClipRepository) AddTagBySlug(ctx context.Context, clipID uuid.UUID, tagSlug string) error {
	query := `INSERT INTO clip_tags (clip_id, tag_id)
		SELECT $1, id FROM tags WHERE slug = $2
		ON CONFLICT DO NOTHING`

	_, err := r.pool.Exec(ctx, query, clipID, tagSlug)
	if err != nil {
		return fmt.Errorf("failed to add tag by slug: %w", err)
	}
	return nil
}

// GetUntaggedClips returns clips whose structural tagging has not completed.
// Results are ordered by created_at DESC and limited to the given count.
func (r *ClipRepository) GetUntaggedClips(ctx context.Context, limit int) ([]models.Clip, error) {
	return r.getClipsForProcessing(ctx, `structural_tagged_at IS NULL`, limit)
}

func (r *ClipRepository) CountPendingStructuralTags(ctx context.Context) (int, error) {
	var count int
	err := r.pool.QueryRow(ctx, `SELECT COUNT(*) FROM clips WHERE structural_tagged_at IS NULL AND is_removed = false`).Scan(&count)
	return count, err
}

// GetClipsNeedingVision returns automated Twitch clips whose public thumbnail
// has not yet been analyzed. Failed calls are delayed to avoid hammering the
// provider. Three clip-specific failures exhaust automatic retries; their error
// and attempt count remain available for review without marking success.
func (r *ClipRepository) GetClipsNeedingVision(ctx context.Context, limit int, createdAfter time.Time) ([]models.Clip, error) {
	return r.getClipsForProcessing(ctx, `
		vision_processed_at IS NULL
		AND vision_attempt_count < 3
		AND submitted_by_user_id IS NULL
		AND thumbnail_url IS NOT NULL
		AND thumbnail_url <> ''
		AND created_at >= $2
		AND (vision_attempted_at IS NULL OR vision_attempted_at < NOW() - INTERVAL '15 minutes')
	`, limit, createdAfter)
}

// GetClipsNeedingTranscription returns only clips whose broadcaster has an
// unexpired OAuth grant for Twitch's official clip download endpoint. As with
// vision, three failed attempts exhaust automatic retries.
func (r *ClipRepository) GetClipsNeedingTranscription(ctx context.Context, limit int) ([]models.Clip, error) {
	return r.getClipsForProcessing(ctx, `
		transcription_processed_at IS NULL
		AND transcription_attempt_count < 3
		AND broadcaster_id IS NOT NULL
		AND (transcription_attempted_at IS NULL OR transcription_attempted_at < NOW() - INTERVAL '15 minutes')
		AND EXISTS (
			SELECT 1 FROM twitch_auth ta
			WHERE ta.twitch_user_id = c.broadcaster_id
			  AND ta.expires_at > NOW()
			  AND 'channel:manage:clips' = ANY(string_to_array(ta.scopes, ' '))
		)
	`, limit)
}

func (r *ClipRepository) getClipsForProcessing(ctx context.Context, condition string, limit int, conditionArgs ...interface{}) ([]models.Clip, error) {
	query := `
		SELECT
			id, twitch_clip_id, twitch_clip_url, embed_url, title,
			creator_name, creator_id, broadcaster_name, broadcaster_id,
			game_id,
			COALESCE(NULLIF(game_name, ''), (SELECT LEFT(g.name, 100) FROM games g WHERE g.twitch_game_id = c.game_id)),
			language, thumbnail_url, duration,
			view_count, created_at, imported_at, vote_score, comment_count,
			favorite_count, is_featured, is_nsfw, is_removed, removed_reason,
			submitted_by_user_id, submitted_at
		FROM clips c
		WHERE is_removed = false
		AND ` + condition + `
		ORDER BY created_at DESC
		LIMIT $1
	`

	queryArgs := append([]interface{}{limit}, conditionArgs...)
	rows, err := r.pool.Query(ctx, query, queryArgs...)
	if err != nil {
		return nil, fmt.Errorf("failed to get untagged clips: %w", err)
	}
	defer rows.Close()

	var clips []models.Clip
	for rows.Next() {
		var clip models.Clip
		err := rows.Scan(
			&clip.ID, &clip.TwitchClipID, &clip.TwitchClipURL, &clip.EmbedURL,
			&clip.Title, &clip.CreatorName, &clip.CreatorID, &clip.BroadcasterName,
			&clip.BroadcasterID, &clip.GameID, &clip.GameName, &clip.Language,
			&clip.ThumbnailURL, &clip.Duration, &clip.ViewCount, &clip.CreatedAt,
			&clip.ImportedAt, &clip.VoteScore, &clip.CommentCount, &clip.FavoriteCount,
			&clip.IsFeatured, &clip.IsNSFW, &clip.IsRemoved, &clip.RemovedReason,
			&clip.SubmittedByUserID, &clip.SubmittedAt,
		)
		if err != nil {
			return nil, fmt.Errorf("failed to scan untagged clip: %w", err)
		}
		clips = append(clips, clip)
	}

	if err := rows.Err(); err != nil {
		return nil, fmt.Errorf("error iterating untagged clips: %w", err)
	}

	return clips, nil
}

// MarkAutoTagged is retained for callers that treat structural tagging as the
// legacy auto-tag stage.
func (r *ClipRepository) MarkAutoTagged(ctx context.Context, clipID uuid.UUID) error {
	_, err := r.pool.Exec(ctx, `UPDATE clips SET auto_tagged_at = NOW(), structural_tagged_at = NOW() WHERE id = $1`, clipID)
	if err != nil {
		return fmt.Errorf("failed to mark clip auto-tagged: %w", err)
	}
	return nil
}

// RecordThumbnailEnrichment atomically stores model provenance, optionally
// applies an accepted title, and marks the vision stage complete.
func (r *ClipRepository) RecordThumbnailEnrichment(ctx context.Context, enrichment *models.ClipEnrichment) error {
	if enrichment == nil {
		return fmt.Errorf("clip enrichment is required")
	}
	tx, err := r.pool.Begin(ctx)
	if err != nil {
		return fmt.Errorf("beginning clip enrichment transaction: %w", err)
	}
	defer tx.Rollback(ctx)

	accepted := false
	if enrichment.TitleAccepted {
		result, updateErr := tx.Exec(ctx, `
			UPDATE clips
			SET title = $2, title_source = 'ai'
			WHERE id = $1 AND title_source = 'twitch' AND submitted_by_user_id IS NULL
		`, enrichment.ClipID, enrichment.SuggestedTitle)
		if updateErr != nil {
			return fmt.Errorf("applying suggested title: %w", updateErr)
		}
		accepted = result.RowsAffected() == 1
	}

	evidence, err := json.Marshal(enrichment.Evidence)
	if err != nil {
		return fmt.Errorf("marshalling enrichment evidence: %w", err)
	}
	_, err = tx.Exec(ctx, `
		INSERT INTO clip_enrichments (
			clip_id, source_title, suggested_title, confidence, basis,
			evidence, tags, title_accepted
		) VALUES ($1, $2, $3, $4, $5, $6, $7, $8)
		ON CONFLICT (clip_id) DO UPDATE SET
			source_title = EXCLUDED.source_title,
			suggested_title = EXCLUDED.suggested_title,
			confidence = EXCLUDED.confidence,
			basis = EXCLUDED.basis,
			evidence = EXCLUDED.evidence,
			tags = EXCLUDED.tags,
			title_accepted = EXCLUDED.title_accepted,
			updated_at = NOW()
	`, enrichment.ClipID, enrichment.SourceTitle, enrichment.SuggestedTitle,
		enrichment.Confidence, enrichment.Basis, evidence, enrichment.Tags, accepted)
	if err != nil {
		return fmt.Errorf("storing clip enrichment: %w", err)
	}

	_, err = tx.Exec(ctx, `
		UPDATE clips
		SET vision_processed_at = NOW(), vision_attempted_at = NOW(),
			vision_attempt_count = vision_attempt_count + 1, vision_error = NULL,
			topics_classified_at = NULL
		WHERE id = $1
	`, enrichment.ClipID)
	if err != nil {
		return fmt.Errorf("marking vision processing complete: %w", err)
	}
	if err := tx.Commit(ctx); err != nil {
		return fmt.Errorf("committing clip enrichment: %w", err)
	}
	return nil
}

// RecordVisionFailure records a clip-specific or persistence failure without
// marking the clip complete. Provider-level pause policy is owned by the
// thumbnail service and scheduler rather than encoded into each queued clip.
func (r *ClipRepository) RecordVisionFailure(ctx context.Context, clipID uuid.UUID, visionErr error) error {
	message := "unknown vision error"
	if visionErr != nil {
		message = visionErr.Error()
	}
	_, err := r.pool.Exec(ctx, `
		UPDATE clips
		SET vision_attempted_at = NOW(), vision_attempt_count = vision_attempt_count + 1,
			vision_error = CASE WHEN vision_attempt_count + 1 >= 3
				THEN 'retry_exhausted: ' || LEFT($2, 983)
				ELSE LEFT($2, 1000) END
		WHERE id = $1 AND vision_processed_at IS NULL AND vision_attempt_count < 3
	`, clipID, message)
	if err != nil {
		return fmt.Errorf("recording vision failure: %w", err)
	}
	return nil
}

// RecordClipTranscript stores authorized Whisper output and marks only the
// transcription stage complete.
func (r *ClipRepository) RecordClipTranscript(ctx context.Context, transcript *models.ClipTranscript) error {
	if transcript == nil {
		return fmt.Errorf("clip transcript is required")
	}
	tx, err := r.pool.Begin(ctx)
	if err != nil {
		return fmt.Errorf("beginning transcript transaction: %w", err)
	}
	defer tx.Rollback(ctx)
	_, err = tx.Exec(ctx, `
		INSERT INTO clip_transcripts (clip_id, language, full_text, segments, source)
		VALUES ($1, NULLIF($2, ''), $3, $4, $5)
		ON CONFLICT (clip_id) DO UPDATE SET
			language = EXCLUDED.language,
			full_text = EXCLUDED.full_text,
			segments = EXCLUDED.segments,
			source = EXCLUDED.source,
			updated_at = NOW()
	`, transcript.ClipID, transcript.Language, transcript.FullText, transcript.Segments, transcript.Source)
	if err != nil {
		return fmt.Errorf("storing clip transcript: %w", err)
	}
	_, err = tx.Exec(ctx, `
		UPDATE clips
		SET transcription_processed_at = NOW(), transcription_attempted_at = NOW(),
			transcription_attempt_count = transcription_attempt_count + 1,
			transcription_error = NULL,
			vision_processed_at = NULL,
			topics_classified_at = NULL
		WHERE id = $1
	`, transcript.ClipID)
	if err != nil {
		return fmt.Errorf("marking transcription complete: %w", err)
	}
	if err := tx.Commit(ctx); err != nil {
		return fmt.Errorf("committing clip transcript: %w", err)
	}
	return nil
}

func (r *ClipRepository) GetClipTranscript(ctx context.Context, clipID uuid.UUID) (*models.ClipTranscript, error) {
	transcript := &models.ClipTranscript{}
	err := r.pool.QueryRow(ctx, `
		SELECT clip_id, COALESCE(language, ''), full_text, segments, source
		FROM clip_transcripts WHERE clip_id = $1
	`, clipID).Scan(
		&transcript.ClipID, &transcript.Language, &transcript.FullText,
		&transcript.Segments, &transcript.Source,
	)
	if err == pgx.ErrNoRows {
		return nil, nil
	}
	if err != nil {
		return nil, fmt.Errorf("getting clip transcript: %w", err)
	}
	return transcript, nil
}

func (r *ClipRepository) RecordTranscriptionFailure(ctx context.Context, clipID uuid.UUID, transcriptionErr error) error {
	message := "unknown transcription error"
	if transcriptionErr != nil {
		message = transcriptionErr.Error()
	}
	_, err := r.pool.Exec(ctx, `
		UPDATE clips
		SET transcription_attempted_at = NOW(),
			transcription_attempt_count = transcription_attempt_count + 1,
			transcription_error = LEFT($2, 1000)
		WHERE id = $1
	`, clipID, message)
	if err != nil {
		return fmt.Errorf("recording transcription failure: %w", err)
	}
	return nil
}

// GetFollowingFeedClips retrieves clips from users and broadcasters that the user follows
func (r *ClipRepository) GetFollowingFeedClips(ctx context.Context, userID uuid.UUID, limit, offset int) ([]*models.ClipWithSubmitter, int, error) {
	query := `
WITH followed_users AS (
SELECT following_id FROM user_follows WHERE follower_id = $1
),
followed_broadcasters AS (
SELECT broadcaster_id FROM broadcaster_follows WHERE user_id = $1
)
,
blocked_users AS (
SELECT blocked_user_id FROM user_blocks WHERE user_id = $1
)
SELECT
c.id, c.twitch_clip_id, c.twitch_clip_url, c.embed_url,
c.title, c.creator_name, c.creator_id, c.broadcaster_name, c.broadcaster_id,
c.game_id, c.game_name, c.language, c.thumbnail_url, c.duration,
c.view_count, c.created_at, c.imported_at, c.vote_score, c.comment_count,
c.favorite_count, c.is_featured, c.is_nsfw, c.is_removed, c.removed_reason,
c.is_hidden, c.submitted_by_user_id, c.submitted_at,
u.id as submitter_id, u.username as submitter_username,
u.display_name as submitter_display_name, u.avatar_url as submitter_avatar_url
FROM clips c
LEFT JOIN users u ON c.submitted_by_user_id = u.id
WHERE c.is_removed = false
AND c.is_hidden = false
AND (
c.submitted_by_user_id IN (SELECT following_id FROM followed_users)
OR c.broadcaster_id IN (SELECT broadcaster_id FROM followed_broadcasters)
)
AND c.submitted_by_user_id NOT IN (SELECT blocked_user_id FROM blocked_users)
ORDER BY c.created_at DESC
LIMIT $2 OFFSET $3
`

	rows, err := r.pool.Query(ctx, query, userID, limit, offset)
	if err != nil {
		return nil, 0, err
	}
	defer rows.Close()

	var clips []*models.ClipWithSubmitter
	for rows.Next() {
		var clip models.ClipWithSubmitter
		var submitterID *uuid.UUID
		var submitterUsername, submitterDisplayName *string
		var submitterAvatarURL *string

		err := rows.Scan(
			&clip.ID, &clip.TwitchClipID, &clip.TwitchClipURL, &clip.EmbedURL,
			&clip.Title, &clip.CreatorName, &clip.CreatorID, &clip.BroadcasterName, &clip.BroadcasterID,
			&clip.GameID, &clip.GameName, &clip.Language, &clip.ThumbnailURL, &clip.Duration,
			&clip.ViewCount, &clip.CreatedAt, &clip.ImportedAt, &clip.VoteScore, &clip.CommentCount,
			&clip.FavoriteCount, &clip.IsFeatured, &clip.IsNSFW, &clip.IsRemoved, &clip.RemovedReason,
			&clip.IsHidden, &clip.SubmittedByUserID, &clip.SubmittedAt,
			&submitterID, &submitterUsername, &submitterDisplayName, &submitterAvatarURL,
		)
		if err != nil {
			return nil, 0, err
		}

		if submitterID != nil {
			clip.SubmittedBy = &models.ClipSubmitterInfo{
				ID:          *submitterID,
				Username:    *submitterUsername,
				DisplayName: *submitterDisplayName,
				AvatarURL:   submitterAvatarURL,
			}
		}

		clips = append(clips, &clip)
	}

	if err = rows.Err(); err != nil {
		return nil, 0, err
	}

	// Get total count
	countQuery := `
WITH followed_users AS (
SELECT following_id FROM user_follows WHERE follower_id = $1
),
followed_broadcasters AS (
SELECT broadcaster_id FROM broadcaster_follows WHERE user_id = $1
),
blocked_users AS (
SELECT blocked_user_id FROM user_blocks WHERE user_id = $1
)
SELECT COUNT(*)
FROM clips c
WHERE c.is_removed = false
AND c.is_hidden = false
AND (
c.submitted_by_user_id IN (SELECT following_id FROM followed_users)
OR c.broadcaster_id IN (SELECT broadcaster_id FROM followed_broadcasters)
)
AND c.submitted_by_user_id NOT IN (SELECT blocked_user_id FROM blocked_users)
`

	var total int
	err = r.pool.QueryRow(ctx, countQuery, userID).Scan(&total)
	if err != nil {
		return nil, 0, err
	}

	return clips, total, nil
}

// DefaultTrendingScoreBatchSize is the number of clips rewritten per
// transaction. Each rewrite is a non-HOT update (the score columns are
// indexed), so every clip with an embedding is inserted into the HNSW index
// again. On the production table a 1000-row batch took 2.7 s warm and 10.5 s
// cold, and under load it passed the 15 s request statement timeout.
const DefaultTrendingScoreBatchSize = 200

// trendingRefreshStatementTimeout bounds each refresh statement. The refresh is
// a background job, so it gets its own budget instead of the 15 s pool default
// meant for requests.
const trendingRefreshStatementTimeout = "60s"

// TrendingRefreshWindow bounds which clips a refresh writes back. Every
// refresh still ranks all visible clips so percentiles stay comparable, but
// only clips created, imported, view-observed or locally engaged with inside
// the window are rewritten; older clips keep their last stored score. On
// production the global percentiles drift a little whenever new clips arrive, which rewrote
// all 78k visible clips about three times a day for no visible change.
const TrendingRefreshWindow = 14 * 24 * time.Hour

// UpdateTrendingScores updates trending_score, hot_score, popularity_index, and engagement_count for all clips
// This should be called periodically (e.g., hourly) by a scheduler job
func (r *ClipRepository) UpdateTrendingScores(ctx context.Context) (int64, error) {
	return r.UpdateTrendingScoresBatched(ctx, DefaultTrendingScoreBatchSize)
}

// beginTrendingRefreshTx starts a transaction with the refresh statement budget.
func beginTrendingRefreshTx(ctx context.Context, conn *pgxpool.Conn) (pgx.Tx, error) {
	tx, err := conn.Begin(ctx)
	if err != nil {
		return nil, err
	}
	if _, err := tx.Exec(ctx, "SET LOCAL statement_timeout = '"+trendingRefreshStatementTimeout+"'"); err != nil {
		_ = tx.Rollback(ctx)
		return nil, err
	}
	return tx, nil
}

func (r *ClipRepository) UpdateTrendingScoresBatched(ctx context.Context, batchSize int) (int64, error) {
	return r.updateTrendingScoresBatched(ctx, batchSize, TrendingRefreshWindow)
}

// updateTrendingScoresBatched rewrites the clips inside window; window <= 0 rewrites every visible clip.
func (r *ClipRepository) updateTrendingScoresBatched(ctx context.Context, batchSize int, window time.Duration) (int64, error) {
	windowArg := trendingRefreshWindowArg(window)
	// Repository unit tests inject the narrow clipDB interface. Keep the
	// original single-statement path available there; production repositories
	// always have rawPool and use the bounded implementation below.
	if r.rawPool == nil {
		result, err := r.pool.Exec(ctx, trendingScoreUpdateQuery, windowArg)
		if err != nil {
			return 0, fmt.Errorf("failed to update trending scores: %w", err)
		}
		return result.RowsAffected(), nil
	}
	if batchSize <= 0 {
		batchSize = DefaultTrendingScoreBatchSize
	}
	conn, err := r.rawPool.Acquire(ctx)
	if err != nil {
		return 0, fmt.Errorf("acquiring trending score connection: %w", err)
	}
	defer conn.Release()
	var locked bool
	if err := conn.QueryRow(ctx, `SELECT pg_try_advisory_lock(hashtext('clpr:trending_score'))`).Scan(&locked); err != nil {
		return 0, fmt.Errorf("acquiring trending score advisory lock: %w", err)
	}
	if !locked {
		return 0, ErrSchedulerLockUnavailable
	}
	defer func() {
		_, _ = conn.Exec(context.Background(), `SELECT pg_advisory_unlock(hashtext('clpr:trending_score'))`)
	}()
	stageTx, err := beginTrendingRefreshTx(ctx, conn)
	if err != nil {
		return 0, fmt.Errorf("beginning trending score snapshot: %w", err)
	}
	// pg_dump retains ACCESS SHARE locks; DELETE avoids an exclusive table lock.
	if _, err := stageTx.Exec(ctx, `DELETE FROM clip_score_refresh_stage`); err != nil {
		_ = stageTx.Rollback(ctx)
		return 0, fmt.Errorf("clearing trending score stage: %w", err)
	}
	if _, err := stageTx.Exec(ctx, trendingScoreStageQuery, windowArg); err != nil {
		_ = stageTx.Rollback(ctx)
		return 0, fmt.Errorf("calculating trending score snapshot: %w", err)
	}
	if err := stageTx.Commit(ctx); err != nil {
		return 0, fmt.Errorf("committing trending score snapshot: %w", err)
	}

	var total int64
	for {
		tx, beginErr := beginTrendingRefreshTx(ctx, conn)
		if beginErr != nil {
			return total, fmt.Errorf("beginning trending score batch: %w", beginErr)
		}
		// A batch can drain stage rows without writing any clip, so the loop
		// ends on an empty stage, not on an empty update.
		var drained, updated int64
		if execErr := tx.QueryRow(ctx, trendingScoreBatchQuery, batchSize).Scan(&drained, &updated); execErr != nil {
			_ = tx.Rollback(ctx)
			return total, fmt.Errorf("applying trending score batch: %w", execErr)
		}
		if commitErr := tx.Commit(ctx); commitErr != nil {
			return total, fmt.Errorf("committing trending score batch: %w", commitErr)
		}
		total += updated
		if drained == 0 {
			return total, nil
		}
	}
}

// recentLocalEngagementClips lists clips with local votes, comments or
// favorites inside the refresh window, so an older clip's engagement-based
// popularity_index is rewritten when it gains local engagement. The
// clip_local_engagement_window (occurred_at, clip_id) index serves it as an
// index-only range scan, and the planner hashes it once per refresh.
const recentLocalEngagementClips = `SELECT le.clip_id FROM clip_local_engagement le WHERE le.occurred_at >= NOW() - $1::interval`

const trendingScoreStageQuery = `
INSERT INTO clip_score_refresh_stage
    (clip_id, trending_score, hot_score, popularity_index, engagement_count, calculated_at)
WITH signals AS (
	SELECT
		id,
		LN(1 + GREATEST(view_count, 0)) AS view_signal,
		LN(1 + GREATEST(
			CASE
				WHEN previous_view_count IS NULL THEN
					view_count::DOUBLE PRECISION /
					GREATEST(EXTRACT(EPOCH FROM (NOW() - created_at)) / 3600.0, 1.0)
				ELSE view_velocity
			END,
			0
		)) AS velocity_signal,
		1.0 / (1.0 + GREATEST(EXTRACT(EPOCH FROM (NOW() - created_at)) / 3600.0, 0) / 24.0) AS freshness_signal,
		CASE WHEN submitted_by_user_id IS NOT NULL THEN 0.35 ELSE 0.0 END AS community_boost,
		view_count + (vote_score * 2) + (comment_count * 3) + (favorite_count * 2) AS engagement,
		(created_at >= NOW() - $1::interval
			OR imported_at >= NOW() - $1::interval
			OR view_count_observed_at >= NOW() - $1::interval
			OR id IN (` + recentLocalEngagementClips + `)) AS in_window
	FROM clips
	WHERE is_removed = false AND is_hidden = false
), ranked AS (
	SELECT
		id,
		PERCENT_RANK() OVER (ORDER BY view_signal) AS view_percentile,
		PERCENT_RANK() OVER (ORDER BY velocity_signal) AS velocity_percentile,
		freshness_signal,
		community_boost,
		engagement,
		in_window
	FROM signals
), scores AS (
	SELECT
		id,
		(view_percentile * 0.30) +
		(velocity_percentile * 0.35) +
		(freshness_signal * 0.15) +
		community_boost AS feed_rank,
		engagement,
		in_window
	FROM ranked
)
SELECT id, feed_rank, feed_rank, engagement, engagement, NOW() FROM scores WHERE in_window
`

// trendingRefreshWindowArg renders the refresh window for the $1::interval
// parameter; a non-positive window means every visible clip.
func trendingRefreshWindowArg(window time.Duration) string {
	if window <= 0 {
		return "1000 years"
	}
	return fmt.Sprintf("%d hours", int64(window.Hours()))
}

const trendingScoreBatchQuery = `
WITH selected AS (
    SELECT clip_id FROM clip_score_refresh_stage ORDER BY clip_id LIMIT $1
), batch AS (
    DELETE FROM clip_score_refresh_stage stage USING selected
    WHERE stage.clip_id = selected.clip_id
    RETURNING stage.clip_id, stage.trending_score, stage.hot_score,
              stage.popularity_index, stage.engagement_count
), updated AS (
    UPDATE clips c SET
        trending_score = batch.trending_score,
        hot_score = batch.hot_score,
        popularity_index = batch.popularity_index,
        engagement_count = batch.engagement_count
    FROM batch
    WHERE c.id = batch.clip_id
      AND (c.trending_score IS NULL OR c.hot_score IS NULL
           OR ABS(c.trending_score - batch.trending_score) > ` + trendingScoreTolerance + `
           OR ABS(c.hot_score - batch.hot_score) > ` + trendingScoreTolerance + `
           OR c.popularity_index IS DISTINCT FROM batch.popularity_index
           OR c.engagement_count IS DISTINCT FROM batch.engagement_count)
    RETURNING 1
)
SELECT (SELECT COUNT(*) FROM batch), (SELECT COUNT(*) FROM updated)`

// trendingScoreTolerance is the smallest score change worth writing. The
// freshness term decays continuously, so every score moves a little each hour,
// but on production only about 5% of clips move by more than this. Each write
// is a non-HOT update that re-inserts the clip into every index, including the
// HNSW embedding index, so rewriting the rest costs disk I/O for no visible
// change in the feed. Comparing against the stored score keeps drift bounded
// by this value.
const trendingScoreTolerance = "0.001"

const trendingScoreUpdateQuery = `
WITH signals AS (
	SELECT id,
		LN(1 + GREATEST(view_count, 0)) AS view_signal,
		LN(1 + GREATEST(CASE WHEN previous_view_count IS NULL THEN
			view_count::DOUBLE PRECISION / GREATEST(EXTRACT(EPOCH FROM (NOW() - created_at)) / 3600.0, 1.0)
			ELSE view_velocity END, 0)) AS velocity_signal,
		1.0 / (1.0 + GREATEST(EXTRACT(EPOCH FROM (NOW() - created_at)) / 3600.0, 0) / 24.0) AS freshness_signal,
		CASE WHEN submitted_by_user_id IS NOT NULL THEN 0.35 ELSE 0.0 END AS community_boost,
		view_count + (vote_score * 2) + (comment_count * 3) + (favorite_count * 2) AS engagement,
		(created_at >= NOW() - $1::interval OR imported_at >= NOW() - $1::interval
			OR view_count_observed_at >= NOW() - $1::interval
			OR id IN (` + recentLocalEngagementClips + `)) AS in_window
	FROM clips WHERE is_removed=false AND is_hidden=false
), ranked AS (
	SELECT id, PERCENT_RANK() OVER (ORDER BY view_signal) AS view_percentile,
		PERCENT_RANK() OVER (ORDER BY velocity_signal) AS velocity_percentile,
		freshness_signal, community_boost, engagement, in_window FROM signals
), scores AS (
	SELECT id, (view_percentile*0.30)+(velocity_percentile*0.35)+
		(freshness_signal*0.15)+community_boost AS feed_rank, engagement, in_window FROM ranked
)
UPDATE clips c SET engagement_count=scores.engagement, trending_score=scores.feed_rank,
hot_score=scores.feed_rank, popularity_index=scores.engagement
FROM scores WHERE c.id=scores.id AND scores.in_window`

// UpdateTrendingScoresForTimeWindow preserves the legacy interface. Mixed-feed
// percentiles require the complete candidate population, so every refresh ranks
// all visible clips regardless of the requested time window.
func (r *ClipRepository) UpdateTrendingScoresForTimeWindow(ctx context.Context, hours int) (int64, error) {
	_ = hours
	return r.UpdateTrendingScores(ctx)
}

// GetClipsByIDs retrieves multiple clips by their IDs
func (r *ClipRepository) GetClipsByIDs(ctx context.Context, clipIDs []uuid.UUID) ([]models.Clip, error) {
	if len(clipIDs) == 0 {
		return []models.Clip{}, nil
	}

	query := fmt.Sprintf(`
		SELECT
			%s
		FROM clips
		WHERE id = ANY($1)
		AND is_removed = false
	`, clipSelectColumns)

	rows, err := r.pool.Query(ctx, query, clipIDs)
	if err != nil {
		return nil, fmt.Errorf("failed to query clips: %w", err)
	}
	defer rows.Close()

	var clips []models.Clip
	for rows.Next() {
		var clip models.Clip
		err := scanClip(rows, &clip, false)
		if err != nil {
			return nil, fmt.Errorf("failed to scan clip: %w", err)
		}
		clips = append(clips, clip)
	}

	if err := rows.Err(); err != nil {
		return nil, fmt.Errorf("rows iteration error: %w", err)
	}

	return clips, nil
}

// ListForSitemapBroadcasters returns broadcasters with 5+ clips for sitemap generation.
func (r *ClipRepository) ListForSitemapBroadcasters(ctx context.Context) ([]models.BroadcasterWithClipCount, error) {
	query := `
		SELECT broadcaster_id, broadcaster_name, COUNT(*) as clip_count, COALESCE(SUM(view_count), 0) as total_views
		FROM clips
		WHERE is_removed = false AND is_hidden = false AND COALESCE(dmca_removed, false) = false AND broadcaster_id IS NOT NULL
		GROUP BY broadcaster_id, broadcaster_name
		HAVING COUNT(*) >= 5
		ORDER BY clip_count DESC
	`
	rows, err := r.pool.Query(ctx, query)
	if err != nil {
		return nil, fmt.Errorf("failed to list sitemap broadcasters: %w", err)
	}
	defer rows.Close()

	var broadcasters []models.BroadcasterWithClipCount
	for rows.Next() {
		var b models.BroadcasterWithClipCount
		if err := rows.Scan(&b.BroadcasterID, &b.BroadcasterName, &b.ClipCount, &b.TotalViews); err != nil {
			return nil, fmt.Errorf("failed to scan broadcaster: %w", err)
		}
		broadcasters = append(broadcasters, b)
	}
	if err := rows.Err(); err != nil {
		return nil, fmt.Errorf("error iterating broadcasters: %w", err)
	}
	return broadcasters, nil
}

// ListClipsForBestOf returns top clips within a date range, ordered by vote_score.
func (r *ClipRepository) ListClipsForBestOf(ctx context.Context, startDate, endDate time.Time, limit, offset int) ([]models.Clip, int, error) {
	countQuery := `
		SELECT COUNT(*)
		FROM clips
		WHERE is_removed = false AND is_hidden = false AND COALESCE(dmca_removed, false) = false AND created_at >= $1 AND created_at < $2
	`
	var total int
	if err := r.pool.QueryRow(ctx, countQuery, startDate, endDate).Scan(&total); err != nil {
		return nil, 0, fmt.Errorf("failed to count best-of clips: %w", err)
	}

	query := fmt.Sprintf(`
		SELECT
			%s
		FROM clips
		WHERE is_removed = false AND is_hidden = false AND COALESCE(dmca_removed, false) = false AND created_at >= $1 AND created_at < $2
		ORDER BY vote_score DESC, view_count DESC
		LIMIT $3 OFFSET $4
	`, clipSelectColumns)
	rows, err := r.pool.Query(ctx, query, startDate, endDate, limit, offset)
	if err != nil {
		return nil, 0, fmt.Errorf("failed to list best-of clips: %w", err)
	}
	defer rows.Close()

	var clips []models.Clip
	for rows.Next() {
		var clip models.Clip
		if err := scanClip(rows, &clip, false); err != nil {
			return nil, 0, fmt.Errorf("failed to scan clip: %w", err)
		}
		clips = append(clips, clip)
	}
	if err := rows.Err(); err != nil {
		return nil, 0, fmt.Errorf("error iterating clips: %w", err)
	}
	return clips, total, nil
}

// ListClipsByGame returns top clips for a game, ordered by vote_score.
func (r *ClipRepository) ListClipsByGame(ctx context.Context, gameID string, limit, offset int) ([]models.Clip, int, error) {
	countQuery := `
		SELECT COUNT(*)
		FROM clips
		WHERE game_id = $1 AND is_removed = false AND is_hidden = false AND COALESCE(dmca_removed, false) = false
	`
	var total int
	if err := r.pool.QueryRow(ctx, countQuery, gameID).Scan(&total); err != nil {
		return nil, 0, fmt.Errorf("failed to count game clips: %w", err)
	}

	query := fmt.Sprintf(`
		SELECT
			%s
		FROM clips
		WHERE game_id = $1 AND is_removed = false AND is_hidden = false AND COALESCE(dmca_removed, false) = false
		ORDER BY vote_score DESC, view_count DESC
		LIMIT $2 OFFSET $3
	`, clipSelectColumns)
	rows, err := r.pool.Query(ctx, query, gameID, limit, offset)
	if err != nil {
		return nil, 0, fmt.Errorf("failed to list game clips: %w", err)
	}
	defer rows.Close()

	var clips []models.Clip
	for rows.Next() {
		var clip models.Clip
		if err := scanClip(rows, &clip, false); err != nil {
			return nil, 0, fmt.Errorf("failed to scan clip: %w", err)
		}
		clips = append(clips, clip)
	}
	if err := rows.Err(); err != nil {
		return nil, 0, fmt.Errorf("error iterating clips: %w", err)
	}
	return clips, total, nil
}

// ListClipsForStreamerGame returns top clips for a broadcaster+game combination.
func (r *ClipRepository) ListClipsForStreamerGame(ctx context.Context, broadcasterID, gameID string, limit, offset int) ([]models.Clip, int, error) {
	countQuery := `
		SELECT COUNT(*)
		FROM clips
		WHERE broadcaster_id = $1 AND game_id = $2 AND is_removed = false AND is_hidden = false AND COALESCE(dmca_removed, false) = false
	`
	var total int
	if err := r.pool.QueryRow(ctx, countQuery, broadcasterID, gameID).Scan(&total); err != nil {
		return nil, 0, fmt.Errorf("failed to count streamer+game clips: %w", err)
	}

	query := fmt.Sprintf(`
		SELECT
			%s
		FROM clips
		WHERE broadcaster_id = $1 AND game_id = $2 AND is_removed = false AND is_hidden = false AND COALESCE(dmca_removed, false) = false
		ORDER BY vote_score DESC, view_count DESC
		LIMIT $3 OFFSET $4
	`, clipSelectColumns)
	rows, err := r.pool.Query(ctx, query, broadcasterID, gameID, limit, offset)
	if err != nil {
		return nil, 0, fmt.Errorf("failed to list streamer+game clips: %w", err)
	}
	defer rows.Close()

	var clips []models.Clip
	for rows.Next() {
		var clip models.Clip
		if err := scanClip(rows, &clip, false); err != nil {
			return nil, 0, fmt.Errorf("failed to scan clip: %w", err)
		}
		clips = append(clips, clip)
	}
	if err := rows.Err(); err != nil {
		return nil, 0, fmt.Errorf("error iterating clips: %w", err)
	}
	return clips, total, nil
}
