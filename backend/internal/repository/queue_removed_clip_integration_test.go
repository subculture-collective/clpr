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

// A clip a moderator removed opens nothing, so the queue and the lists of voted
// clips leave it out, and moving the others counts only the clips people see.
func TestQueueAndVotesLeaveRemovedClipsOut(t *testing.T) {
	ctx := context.Background()
	pool := testutil.SetupTestDB(t)
	defer testutil.CleanupTestDB(t, pool)
	testutil.TruncateTables(t, pool, "queue_items", "votes", "clips", "users")

	owner := insertStaffViewUser(t, pool, "queue-owner")
	repo := NewQueueRepository(pool)
	empty, err := repo.GetUserQueue(ctx, owner, 10)
	require.NoError(t, err)
	require.NotNil(t, empty)

	items := map[string]uuid.UUID{}
	for _, title := range []string{"first", "removed", "second", "third"} {
		clip := insertStaffViewClip(t, pool, title)
		item := &models.QueueItem{ID: uuid.New(), UserID: owner, ClipID: clip}
		require.NoError(t, repo.AddItem(ctx, item))
		items[title] = item.ID
		_, err := pool.Exec(ctx, `INSERT INTO votes (user_id, clip_id, vote_type) VALUES ($1, $2, 1)`, owner, clip)
		require.NoError(t, err)
	}
	setRemoved := func(removed bool) {
		_, err := pool.Exec(ctx, `UPDATE clips SET is_removed = $1 WHERE title = 'removed'`, removed)
		require.NoError(t, err)
	}
	titles := func() []string {
		t.Helper()
		queue, err := repo.GetUserQueue(ctx, owner, 10)
		require.NoError(t, err)
		count, err := repo.GetQueueCount(ctx, owner)
		require.NoError(t, err)
		require.Len(t, queue, count)
		var got []string
		for _, item := range queue {
			got = append(got, item.Clip.Title)
		}
		return got
	}

	setRemoved(true)
	require.Equal(t, []string{"first", "second", "third"}, titles())
	voted, total, err := NewVoteRepository(pool).GetUserVotedClips(ctx, owner, 1, 10, 0)
	require.NoError(t, err)
	require.Equal(t, 3, total)
	require.Len(t, voted, 3)

	require.NoError(t, repo.ReorderItem(ctx, items["third"], owner, 2))
	require.Equal(t, []string{"first", "third", "second"}, titles())
	require.NoError(t, repo.ReorderItem(ctx, items["first"], owner, 3))
	require.Equal(t, []string{"third", "second", "first"}, titles())

	setRemoved(false)
	require.Equal(t, []string{"third", "second", "first", "removed"}, titles())
}
