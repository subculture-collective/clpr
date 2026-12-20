package repository

import (
	"context"
	"time"

	"git.subcult.tv/subculture-collective/clpr/internal/models"
	"git.subcult.tv/subculture-collective/clpr/internal/utils"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
)

// ListClipsToIndex returns the public clips after the given ID in ID order,
// with their transcripts. A positive importedWithin keeps only clips imported
// in that period.
func (r *ClipRepository) ListClipsToIndex(ctx context.Context, after uuid.UUID, limit int, importedWithin time.Duration) ([]models.Clip, error) {
	rows, err := r.pool.Query(ctx, `
		SELECT id, twitch_clip_id, twitch_clip_url, embed_url, title,
		       creator_name, creator_id, broadcaster_name, broadcaster_id,
		       game_id, game_name, language, thumbnail_url, duration,
		       view_count, created_at, imported_at, vote_score,
		       comment_count, favorite_count, is_featured, is_nsfw,
		       is_removed, removed_reason, submitted_by_user_id, is_hidden, dmca_removed,
		       (SELECT t.full_text FROM clip_transcripts t WHERE t.clip_id = clips.id)
		FROM clips
		WHERE id > $1 AND NOT is_removed AND NOT is_hidden AND NOT dmca_removed
		  AND ($3::float8 <= 0 OR imported_at > NOW() - make_interval(secs => $3::float8))
		ORDER BY id
		LIMIT $2`, after, limit, importedWithin.Seconds())
	if err != nil {
		return nil, err
	}
	return pgx.CollectRows(rows, func(row pgx.CollectableRow) (clip models.Clip, err error) {
		err = row.Scan(
			&clip.ID, &clip.TwitchClipID, &clip.TwitchClipURL, &clip.EmbedURL,
			&clip.Title, &clip.CreatorName, &clip.CreatorID, &clip.BroadcasterName,
			&clip.BroadcasterID, &clip.GameID, &clip.GameName, &clip.Language,
			&clip.ThumbnailURL, &clip.Duration, &clip.ViewCount, &clip.CreatedAt,
			&clip.ImportedAt, &clip.VoteScore, &clip.CommentCount, &clip.FavoriteCount,
			&clip.IsFeatured, &clip.IsNSFW, &clip.IsRemoved, &clip.RemovedReason,
			&clip.SubmittedByUserID, &clip.IsHidden, &clip.DMCARemoved, &clip.Transcript,
		)
		return clip, err
	})
}

// ListNonPublicClipIDs returns the clips search must not show.
func (r *ClipRepository) ListNonPublicClipIDs(ctx context.Context) ([]uuid.UUID, error) {
	rows, err := r.pool.Query(ctx, `SELECT id FROM clips WHERE is_removed OR is_hidden OR dmca_removed`)
	if err != nil {
		return nil, err
	}
	return pgx.CollectRows(rows, pgx.RowTo[uuid.UUID])
}

// ListUsersToIndex returns the users search may show after the given ID in ID
// order, with only the fields the index holds.
func (r *ClipRepository) ListUsersToIndex(ctx context.Context, after uuid.UUID, limit int) ([]models.User, error) {
	rows, err := r.pool.Query(ctx, `
		SELECT id, twitch_id, username, COALESCE(display_name, username),
		       bio, karma_points, role, is_banned, created_at
		FROM users
		WHERE id > $1 AND is_banned = false
		ORDER BY id
		LIMIT $2`, after, limit)
	if err != nil {
		return nil, err
	}
	return pgx.CollectRows(rows, func(row pgx.CollectableRow) (u models.User, err error) {
		err = row.Scan(&u.ID, &u.TwitchID, &u.Username, &u.DisplayName,
			&u.Bio, &u.KarmaPoints, &u.Role, &u.IsBanned, &u.CreatedAt)
		return u, err
	})
}

// ListTagsToIndex returns the visible tags after the given ID in ID order.
func (r *ClipRepository) ListTagsToIndex(ctx context.Context, after uuid.UUID, limit int) ([]models.Tag, error) {
	rows, err := r.pool.Query(ctx, `
		SELECT t.id, t.name, t.slug, t.description, t.usage_count, t.created_at
		FROM tags t
		WHERE t.id > $1 AND `+utils.VisibleTagPredicate("t")+`
		ORDER BY t.id
		LIMIT $2`, after, limit)
	if err != nil {
		return nil, err
	}
	return pgx.CollectRows(rows, func(row pgx.CollectableRow) (t models.Tag, err error) {
		err = row.Scan(&t.ID, &t.Name, &t.Slug, &t.Description, &t.UsageCount, &t.CreatedAt)
		return t, err
	})
}

// ListGamesToIndex returns every Twitch category with a public clip.
func (r *ClipRepository) ListGamesToIndex(ctx context.Context) ([]models.GameSearchResult, error) {
	rows, err := r.pool.Query(ctx, `
		SELECT c.game_id, COALESCE(MAX(g.name), MAX(c.game_name)), COUNT(*)
		FROM clips c LEFT JOIN games g ON g.twitch_game_id = c.game_id
		WHERE c.game_id <> '' AND COALESCE(g.name, c.game_name) IS NOT NULL
		  AND NOT c.is_removed AND NOT c.is_hidden AND NOT c.dmca_removed
		GROUP BY c.game_id`)
	if err != nil {
		return nil, err
	}
	return pgx.CollectRows(rows, func(row pgx.CollectableRow) (g models.GameSearchResult, err error) {
		err = row.Scan(&g.ID, &g.Name, &g.ClipCount)
		return g, err
	})
}
