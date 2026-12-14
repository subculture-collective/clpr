//go:build integration

package repository

import (
	"context"
	"testing"

	"git.subcult.tv/subculture-collective/clpr/internal/testutil"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgxpool"
)

func insertRelatedClip(t *testing.T, pool *pgxpool.Pool, game, broadcaster string, votes int) uuid.UUID {
	t.Helper()
	id, twitchID := uuid.New(), uuid.NewString()
	if _, err := pool.Exec(context.Background(), `
		INSERT INTO clips (
			id, twitch_clip_id, twitch_clip_url, embed_url, title,
			creator_name, broadcaster_name, broadcaster_id, game_id, vote_score, created_at
		) VALUES ($1, $2, $3, $4, 'Related clip', 'creator', $5, $5, $6, $7, NOW())
	`, id, twitchID, "https://clips.twitch.tv/"+twitchID, "https://clips.twitch.tv/embed?clip="+twitchID,
		broadcaster, game, votes); err != nil {
		t.Fatalf("insert clip: %v", err)
	}
	t.Cleanup(func() { _, _ = pool.Exec(context.Background(), `DELETE FROM clips WHERE id = $1`, id) })
	return id
}

func TestClipRepository_GetRelatedScoresByGameBroadcasterAndTags(t *testing.T) {
	pool := testutil.SetupTestDB(t)
	ctx := context.Background()
	repo := NewClipRepository(pool)
	suffix := uuid.NewString()[:8]
	game, other := "game-"+suffix, "other-game-"+suffix
	bc, otherBC := "bc-"+suffix, "other-bc-"+suffix

	source := insertRelatedClip(t, pool, game, bc, 0)
	both := insertRelatedClip(t, pool, game, bc, 1)          // game 3 + broadcaster 2 = 5
	sameGame := insertRelatedClip(t, pool, game, otherBC, 9) // 3
	sameBC := insertRelatedClip(t, pool, other, bc, 9)       // 2
	tagged := insertRelatedClip(t, pool, other, otherBC, 5)  // 1 tag
	unrelated := insertRelatedClip(t, pool, other, otherBC, 99)
	removed := insertRelatedClip(t, pool, game, bc, 50)
	if _, err := pool.Exec(ctx, `UPDATE clips SET is_removed = true WHERE id = $1`, removed); err != nil {
		t.Fatalf("remove clip: %v", err)
	}

	tagID := uuid.New()
	if _, err := pool.Exec(ctx, `INSERT INTO tags (id, name, slug) VALUES ($1, $2, $2)`, tagID, "t"+suffix); err != nil {
		t.Fatalf("insert tag: %v", err)
	}
	t.Cleanup(func() { _, _ = pool.Exec(ctx, `DELETE FROM tags WHERE id = $1`, tagID) })
	for _, id := range []uuid.UUID{source, tagged} {
		if _, err := pool.Exec(ctx, `INSERT INTO clip_tags (clip_id, tag_id) VALUES ($1, $2)`, id, tagID); err != nil {
			t.Fatalf("tag clip: %v", err)
		}
	}

	got, err := repo.GetRelated(ctx, source, 10)
	if err != nil {
		t.Fatalf("GetRelated: %v", err)
	}
	want := []uuid.UUID{both, sameGame, sameBC, tagged}
	if len(got) != len(want) {
		t.Fatalf("got %d clips, want %d", len(got), len(want))
	}
	for i, id := range want {
		if got[i].ID != id {
			t.Fatalf("position %d = %s, want %s", i, got[i].ID, id)
		}
	}
	for _, c := range got {
		if c.ID == unrelated || c.ID == removed || c.ID == source {
			t.Fatalf("unexpected clip %s in results", c.ID)
		}
	}
}
