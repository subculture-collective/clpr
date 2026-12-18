//go:build integration

package repository

import (
	"context"
	"errors"
	"testing"
	"time"

	"git.subcult.tv/subculture-collective/clpr/internal/models"
	"git.subcult.tv/subculture-collective/clpr/internal/testutil"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
)

func TestPublicLandingPageInventory(t *testing.T) {
	pool := testutil.SetupTestDB(t)
	ctx := context.Background()
	channel, game := uuid.NewString(), uuid.NewString()
	start := time.Date(2035, 3, 1, 0, 0, 0, 0, time.UTC)
	t.Cleanup(func() {
		_, _ = pool.Exec(ctx, "DELETE FROM clips WHERE broadcaster_id=$1", channel)
		_, _ = pool.Exec(ctx, "DELETE FROM games WHERE twitch_game_id=$1", game)
	})
	_, err := pool.Exec(ctx, `INSERT INTO clips(id, twitch_clip_id, twitch_clip_url, embed_url, title,
        creator_name, broadcaster_name, broadcaster_id, game_id, created_at, is_hidden, dmca_removed, is_removed)
        SELECT gen_random_uuid(), $1 || n, 'https://clips.twitch.tv/example', 'https://clips.twitch.tv/embed',
        'clip-' || n, 'creator', $1, $1, $2, $3, n=2, n=3, n=4 FROM generate_series(1,4) n`, channel, game, start)
	if err != nil {
		t.Fatal(err)
	}
	repo := NewClipRepository(pool)
	check := func(rows []models.Clip, total int, err error) {
		t.Helper()
		if err != nil || total != 1 || len(rows) != 1 || rows[0].Title != "clip-1" {
			t.Errorf("wanted only the public clip, got %d rows, total %d, err %v", len(rows), total, err)
		}
	}
	check(repo.ListClipsForBestOf(ctx, start, start.Add(time.Hour), 10, 0))
	check(repo.ListClipsByGame(ctx, game, 10, 0))
	check(repo.ListClipsForStreamerGame(ctx, channel, game, 10, 0))
	check(repo.ListClipsByBroadcaster(ctx, channel, "popular", 10, 0))
	if _, err := NewGameRepository(pool).GetBySlug(ctx, game); !errors.Is(err, pgx.ErrNoRows) {
		t.Errorf("missing game should map to a 404, got %v", err)
	}

	if _, err := pool.Exec(ctx, "INSERT INTO games (id,twitch_game_id,name,slug) VALUES ($1,$2,'Chess',$3)", uuid.New(), game, game); err != nil {
		t.Fatal(err)
	}
	games, err := NewBroadcasterRepository(pool).ListBroadcasterGames(ctx, channel)
	if err != nil || len(games) != 1 || games[0].Slug != game || games[0].ClipCount != 1 {
		t.Fatalf("unexpected game links: %v, err %v", games, err)
	}
	broadcasters, err := NewGameRepository(pool).ListTopBroadcastersForGame(ctx, game, 10)
	if err != nil || len(broadcasters) != 1 || broadcasters[0].ClipCount != 1 {
		t.Fatalf("unexpected broadcaster links: %v, err %v", broadcasters, err)
	}
}
