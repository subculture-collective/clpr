//go:build integration

package repository

import (
	"context"
	"testing"
	"time"

	"git.subcult.tv/subculture-collective/clpr/internal/testutil"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
)

func TestCommentAuthorWithoutDisplayName(t *testing.T) {
	ctx := context.Background()
	pool := testutil.SetupTestDB(t)
	testutil.TruncateTables(t, pool, "clips", "users")
	author := uuid.New()
	_, err := pool.Exec(ctx, "INSERT INTO users (id, username) VALUES ($1, 'reader')", author)
	require.NoError(t, err)
	clip := createAuditTestClip(t, NewClipRepository(pool), "thread", "thread", "thread", time.Now().UTC(), nil, nil)
	root := uuid.New()
	_, err = pool.Exec(ctx, `INSERT INTO comments (id, clip_id, user_id, content, parent_comment_id)
		VALUES ($1, $2, $3, 'root', NULL), (gen_random_uuid(), $2, $3, 'reply', $1)`, root, clip.ID, author)
	require.NoError(t, err)
	repo := NewCommentRepository(pool)
	check := func(rows []CommentWithAuthor, err error) {
		t.Helper()
		require.NoError(t, err)
		require.NotEmpty(t, rows)
		for _, row := range rows {
			require.Equal(t, "reader", row.AuthorDisplayName)
		}
	}
	check(repo.ListByClipID(ctx, clip.ID, "new", 10, 0, nil))
	check(repo.GetTopLevelComments(ctx, clip.ID, 10, 0, nil))
	check(repo.GetReplies(ctx, root, 10, 0, nil))
	check(repo.GetRepliesForParents(ctx, []uuid.UUID{root}, 10, nil))
	check(repo.GetCommentTree(ctx, root, nil))
	rows, _, err := repo.ListByUserID(ctx, author, 10, 0)
	check(rows, err)
	one, err := repo.GetByID(ctx, root, nil)
	require.NoError(t, err)
	require.Equal(t, "reader", one.AuthorDisplayName)
	_, err = pool.Exec(ctx, "UPDATE users SET display_name='Reader One' WHERE id=$1", author)
	require.NoError(t, err)
	one, err = repo.GetByID(ctx, root, nil)
	require.NoError(t, err)
	require.Equal(t, "Reader One", one.AuthorDisplayName)
}
