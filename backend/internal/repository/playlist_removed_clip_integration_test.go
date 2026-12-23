//go:build integration

package repository

import (
	"context"
	"testing"

	"git.subcult.tv/subculture-collective/clpr/internal/models"
	"git.subcult.tv/subculture-collective/clpr/internal/testutil"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
)

// A clip a moderator removed opens nothing, so playlists leave it out until it
// is restored.
func TestPlaylistsLeaveRemovedClipsOut(t *testing.T) {
	ctx := context.Background()
	pool := testutil.SetupTestDB(t)
	defer testutil.CleanupTestDB(t, pool)
	testutil.TruncateTables(t, pool, "playlist_items", "playlists", "clips", "users")

	repo := NewPlaylistRepository(pool)
	owner := uuid.New()
	_, err := pool.Exec(ctx, `INSERT INTO users (id, twitch_id, username) VALUES ($1, $2, 'removed-clip-owner')`, owner, uuid.NewString())
	require.NoError(t, err)
	playlist := &models.Playlist{ID: uuid.New(), UserID: owner, Title: "Mixed", Visibility: models.PlaylistVisibilityPublic}
	require.NoError(t, repo.Create(ctx, playlist))

	ids := []uuid.UUID{uuid.New(), uuid.New(), uuid.New()}
	for _, id := range ids {
		_, err = pool.Exec(ctx, `INSERT INTO clips (id, twitch_clip_id, twitch_clip_url, embed_url, title, creator_name, broadcaster_name, created_at)
			VALUES ($1, $2, 'https://clips.twitch.tv/x', 'https://clips.twitch.tv/embed?clip=x', 'clip', 'creator', 'broadcaster', NOW())`, id, id.String())
		require.NoError(t, err)
	}
	writer := NewPlaylistMembershipWriter(repo)
	require.NoError(t, writer.Add(ctx, playlist.ID, ids))

	listed := func() []uuid.UUID {
		t.Helper()
		clips, total, err := repo.GetClips(ctx, playlist.ID, 10, 0)
		require.NoError(t, err)
		count, err := repo.GetClipCount(ctx, playlist.ID)
		require.NoError(t, err)
		mine, _, err := repo.ListByUserID(ctx, owner, nil, 10, 0)
		require.NoError(t, err)
		require.Len(t, mine, 1)
		require.Equal(t, []int{len(clips), len(clips), len(clips), len(clips)}, []int{total, count, mine[0].ClipCount, len(mine[0].PreviewClips)})
		var got []uuid.UUID
		for _, clip := range clips {
			got = append(got, clip.ID)
		}
		return got
	}
	require.Equal(t, ids, listed())

	_, err = pool.Exec(ctx, "UPDATE clips SET is_removed = true WHERE id = $1", ids[1])
	require.NoError(t, err)
	require.Equal(t, []uuid.UUID{ids[0], ids[2]}, listed())

	require.NoError(t, writer.Reorder(ctx, playlist.ID, []uuid.UUID{ids[2], ids[0]}))
	require.Equal(t, []uuid.UUID{ids[2], ids[0]}, listed())
	require.ErrorIs(t, writer.Reorder(ctx, playlist.ID, []uuid.UUID{ids[2]}), ErrPlaylistMembershipMismatch)
	require.ErrorIs(t, writer.Reorder(ctx, playlist.ID, ids), ErrPlaylistMembershipMismatch)

	_, err = pool.Exec(ctx, "UPDATE clips SET is_removed = false WHERE id = $1", ids[1])
	require.NoError(t, err)
	require.Len(t, listed(), 3)
}
