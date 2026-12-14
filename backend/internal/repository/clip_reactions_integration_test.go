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

func TestListReactions(t *testing.T) {
	ctx := context.Background()
	pool := testutil.SetupTestDB(t)
	conn, err := pool.Acquire(ctx)
	require.NoError(t, err)
	defer conn.Release()
	_, err = conn.Exec(ctx, `CREATE TEMP TABLE votes (clip_id uuid, user_id uuid, vote_type smallint);
 CREATE TEMP TABLE favorites (clip_id uuid,user_id uuid)`)
	require.NoError(t, err)
	viewer, other, a, b := uuid.New(), uuid.New(), uuid.New(), uuid.New()
	_, err = conn.Exec(ctx, "INSERT INTO votes VALUES ($1,$2,1),($1,$3,-1)", a, viewer, other)
	require.NoError(t, err)
	_, err = conn.Exec(ctx, "INSERT INTO favorites VALUES ($1,$2),($3,$4)", a, other, b, viewer)
	require.NoError(t, err)
	repo := &ClipRepository{pool: conn}
	clips := []models.Clip{{ID: a}, {ID: b}, {ID: a}}
	for len(clips) < 25 {
		clips = append(clips, models.Clip{ID: uuid.New()})
	}
	for _, user := range []*uuid.UUID{&viewer, &other, nil} {
		got, err := repo.ListReactions(ctx, clips, user)
		require.NoError(t, err)
		require.Len(t, got, 24)
		require.Equal(t, 1, got[a].Upvotes)
		require.Equal(t, 1, got[a].Downvotes)
		require.Equal(t, user == &other, got[a].IsFavorited)
		require.Equal(t, user == &viewer, got[b].IsFavorited)
		require.Nil(t, got[b].UserVote)
		require.Equal(t, ClipReactions{}, got[clips[3].ID])
		if user == nil {
			require.Nil(t, got[a].UserVote)
		} else if user == &viewer {
			require.NotNil(t, got[a].UserVote)
			require.Equal(t, int16(1), *got[a].UserVote)
		} else {
			require.NotNil(t, got[a].UserVote)
			require.Equal(t, int16(-1), *got[a].UserVote)
		}
	}
}
