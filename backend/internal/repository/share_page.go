package repository

import (
	"context"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
)

// GetSharePage returns public display data for an anonymous link preview.
// Pick a recent, safe thumbnail without loading profiles or viewer-specific data.
func (r *ClipRepository) GetSharePage(ctx context.Context, kind, id string) (name string, image *string, err error) {
	const visible = " AND NOT is_hidden AND NOT is_removed AND NOT COALESCE(dmca_removed, false) AND is_nsfw = false"
	const pick = " ORDER BY NULLIF(thumbnail_url, '') IS NULL, created_at DESC, id LIMIT 1"
	var row pgx.Row
	switch kind {
	case "creator":
		row = r.pool.QueryRow(ctx, "SELECT creator_name, thumbnail_url FROM clips WHERE creator_id = $1"+visible+pick, id)
	case "broadcaster":
		row = r.pool.QueryRow(ctx, "SELECT broadcaster_name, thumbnail_url FROM clips WHERE (broadcaster_id = $1 OR broadcaster_name = $1)"+visible+
			" ORDER BY (broadcaster_id = $1) DESC NULLS LAST, NULLIF(thumbnail_url, '') IS NULL, created_at DESC, id LIMIT 1", id)
	case "game", "twitch-category":
		// Both the internal UUID and the Twitch category ID are valid links.
		const game = `SELECT name, COALESCE(NULLIF(box_art_url, ''), (
            SELECT thumbnail_url FROM clips WHERE game_id = games.twitch_game_id` + visible + pick + `
        )) FROM games WHERE `
		if uid, parseErr := uuid.Parse(id); parseErr == nil {
			row = r.pool.QueryRow(ctx, game+"id = $1", uid)
		} else {
			row = r.pool.QueryRow(ctx, game+"twitch_game_id = $1", id)
		}
	default:
		return "", nil, pgx.ErrNoRows
	}
	err = row.Scan(&name, &image)
	return name, image, err
}
