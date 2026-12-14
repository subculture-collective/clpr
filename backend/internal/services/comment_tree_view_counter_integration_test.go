//go:build integration

package services

import (
	"context"
	"fmt"
	"testing"

	"git.subcult.tv/subculture-collective/clpr/internal/repository"
	"git.subcult.tv/subculture-collective/clpr/internal/testutil"
	"github.com/google/uuid"
)

func insertTreeTestClip(t *testing.T, ctx context.Context, exec func(context.Context, string, ...any) error) uuid.UUID {
	t.Helper()
	id := uuid.New()
	if err := exec(ctx, `INSERT INTO clips (id, twitch_clip_id, twitch_clip_url, embed_url, title, creator_name, broadcaster_name, created_at)
		VALUES ($1, $2, 'https://clips.example/t', 'https://clips.example/e', 'tree', 'creator', 'broadcaster', NOW())`,
		id, "tree-"+id.String()); err != nil {
		t.Fatal(err)
	}
	return id
}

// The reply tree used to cost one query per comment. It now loads one level
// per query and must still return the same nesting, order and depth limit.
func TestListCommentsWithRepliesBuildsTreeByLevel(t *testing.T) {
	pool := testutil.SetupTestDB(t)
	testutil.TruncateTables(t, pool, "clips", "users")
	ctx := context.Background()
	exec := func(ctx context.Context, sql string, args ...any) error { _, err := pool.Exec(ctx, sql, args...); return err }

	author := uuid.New()
	if err := exec(ctx, `INSERT INTO users (id, twitch_id, username, display_name) VALUES ($1, $2, 'tree-author', 'Tree Author')`, author, "tree-"+author.String()[:20]); err != nil {
		t.Fatal(err)
	}
	clipID := insertTreeTestClip(t, ctx, exec)

	comment := func(parent *uuid.UUID, score int, content string) uuid.UUID {
		t.Helper()
		id := uuid.New()
		if err := exec(ctx, `INSERT INTO comments (id, clip_id, user_id, parent_comment_id, content) VALUES ($1, $2, $3, $4, $5)`,
			id, clipID, author, parent, content); err != nil {
			t.Fatal(err)
		}
		if err := exec(ctx, `UPDATE comments SET vote_score = $2 WHERE id = $1`, id, score); err != nil {
			t.Fatal(err)
		}
		return id
	}

	rootA := comment(nil, 5, "root a")
	rootB := comment(nil, 1, "root b")
	low := comment(&rootA, 1, "a low")
	high := comment(&rootA, 9, "a high")
	comment(&rootB, 0, "b reply")
	// A chain deeper than MaxNestingDepth below "a high".
	parent := high
	for depth := 2; depth <= MaxNestingDepth+1; depth++ {
		parent = comment(&parent, 0, fmt.Sprintf("depth %d", depth))
	}

	svc := NewCommentService(repository.NewCommentRepository(pool), repository.NewClipRepository(pool), nil, nil, nil)
	nodes, err := svc.ListCommentsWithReplies(ctx, clipID, "top", 10, 0, nil, true)
	if err != nil {
		t.Fatal(err)
	}
	if len(nodes) != 2 || nodes[0].ID != rootA || nodes[1].ID != rootB {
		t.Fatalf("unexpected roots: %d", len(nodes))
	}
	a := nodes[0].Replies
	if len(a) != 2 || a[0].ID != high || a[1].ID != low {
		t.Fatalf("root a replies not ordered by score: %d", len(a))
	}
	if len(nodes[1].Replies) != 1 || nodes[1].Replies[0].RenderedContent == "" {
		t.Fatalf("root b reply missing or unrendered")
	}

	// Count levels below root a along the chain; the deepest level loaded is
	// MaxNestingDepth-1, as before.
	levels, node := 0, nodes[0]
	for len(node.Replies) > 0 {
		node = node.Replies[0]
		levels++
	}
	if levels != MaxNestingDepth-1 {
		t.Fatalf("loaded %d reply levels, want %d", levels, MaxNestingDepth-1)
	}
}

// Views are buffered and written per clip in one UPDATE per flush.
func TestViewCounterFlushesBufferedViews(t *testing.T) {
	pool := testutil.SetupTestDB(t)
	testutil.TruncateTables(t, pool, "clips")
	ctx := context.Background()
	exec := func(ctx context.Context, sql string, args ...any) error { _, err := pool.Exec(ctx, sql, args...); return err }
	clipID := insertTreeTestClip(t, ctx, exec)
	if err := exec(ctx, `UPDATE clips SET view_count = 98 WHERE id = $1`, clipID); err != nil {
		t.Fatal(err)
	}

	svc := &ClipService{clipRepo: repository.NewClipRepository(pool)}
	counter := &viewCounter{}
	counter.start.Do(func() {}) // flush by hand, not on the ticker
	for range 5 {
		counter.record(svc, clipID, nil)
	}
	counter.flush(ctx, svc)

	var views int64
	if err := pool.QueryRow(ctx, `SELECT view_count FROM clips WHERE id = $1`, clipID).Scan(&views); err != nil {
		t.Fatal(err)
	}
	if views != 103 {
		t.Fatalf("view_count = %d, want 103", views)
	}
	if counter.pending != nil {
		t.Fatal("flush left views pending")
	}
}
