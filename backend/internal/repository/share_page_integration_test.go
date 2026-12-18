//go:build integration

package repository

import (
	"context"
	"errors"
	"testing"

	"git.subcult.tv/subculture-collective/clpr/internal/testutil"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
)

func TestSharePagePublicThumbnails(t *testing.T) {
	pool := testutil.SetupTestDB(t)
	repo := NewClipRepository(pool)
	ctx := context.Background()
	id := uuid.NewString()
	gameID := uuid.New()
	game := "game-" + id
	t.Cleanup(func() {
		_, _ = pool.Exec(ctx, "DELETE FROM clips WHERE creator_id=$1", id)
		_, _ = pool.Exec(ctx, "DELETE FROM games WHERE id=$1", gameID)
	})
	_, err := pool.Exec(ctx, "INSERT INTO games (id,twitch_game_id,name,slug) VALUES ($1,$2::text,'Demo',$2::text)", gameID, game)
	if err != nil {
		t.Fatal(err)
	}
	_, err = pool.Exec(ctx, `INSERT INTO clips(twitch_clip_id,twitch_clip_url,embed_url,title,
    creator_name,creator_id,broadcaster_name,broadcaster_id,game_id,created_at,
    is_hidden,is_removed,dmca_removed,is_nsfw,thumbnail_url)
    SELECT $1 || n, 'https://clips.twitch.tv/demo', 'https://clips.twitch.tv/embed','Title',
    'Maker',$1::text,'Channel',$1::text,$2,now()+n*interval '1 minute',
    n=2,n=3,n=4,n=5,'/thumb-'||n FROM generate_series(1,5) n`, id, game)
	if err != nil {
		t.Fatal(err)
	}
	for _, tc := range []struct{ kind, id, name string }{
		{"creator", id, "Maker"}, {"broadcaster", id, "Channel"}, {"game", game, "Demo"}, {"twitch-category", gameID.String(), "Demo"},
	} {
		name, image, err := repo.GetSharePage(ctx, tc.kind, tc.id)
		if err != nil || name != tc.name || image == nil || *image != "/thumb-1" {
			t.Errorf("%s returned an unexpected preview, err %v", tc.kind, err)
		}
	}
	if _, err = pool.Exec(ctx, "UPDATE clips SET is_hidden=true WHERE creator_id=$1", id); err != nil {
		t.Fatal(err)
	}
	if _, _, err = repo.GetSharePage(ctx, "creator", id); !errors.Is(err, pgx.ErrNoRows) {
		t.Fatalf("hidden creator lookup: %v", err)
	}
}
