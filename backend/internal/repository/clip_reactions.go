package repository

import (
	"context"
	"fmt"

	"git.subcult.tv/subculture-collective/clpr/internal/models"
	"github.com/google/uuid"
)

type ClipReactions struct {
	Upvotes, Downvotes int
	UserVote           *int16
	IsFavorited        bool
	// How far the viewer has watched, in seconds.
	Progress int
	Finished bool
}

// ListReactions reads one page in a single round trip. Start from the requested
// IDs so a favorite without votes still appears. A nil viewer matches no user.
func (r *ClipRepository) ListReactions(ctx context.Context, clips []models.Clip, viewer *uuid.UUID) (map[uuid.UUID]ClipReactions, error) {
	if len(clips) == 0 {
		return nil, nil
	}
	ids := make([]uuid.UUID, len(clips))
	for i := range clips {
		ids[i] = clips[i].ID
	}
	rows, err := r.pool.Query(ctx, `
 SELECT page.id, count(*) FILTER (WHERE v.vote_type = 1),
        count(*) FILTER (WHERE v.vote_type = -1),
        max(v.vote_type) FILTER (WHERE v.user_id = $2),
        EXISTS (SELECT 1 FROM favorites f WHERE f.user_id = $2 AND f.clip_id = page.id),
        COALESCE(h.progress_seconds, 0), COALESCE(h.completed, false)
 FROM (SELECT DISTINCT unnest($1::uuid[]) AS id) page
 LEFT JOIN votes v ON v.clip_id = page.id
 LEFT JOIN watch_history h ON h.user_id = $2 AND h.clip_id = page.id
 GROUP BY page.id, h.progress_seconds, h.completed`, ids, viewer)
	if err != nil {
		return nil, fmt.Errorf("list clip reactions: %w", err)
	}
	defer rows.Close()
	result := make(map[uuid.UUID]ClipReactions, len(ids))
	for rows.Next() {
		var id uuid.UUID
		var item ClipReactions
		if err := rows.Scan(&id, &item.Upvotes, &item.Downvotes, &item.UserVote, &item.IsFavorited, &item.Progress, &item.Finished); err != nil {
			return nil, err
		}
		result[id] = item
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	return result, nil
}
