//go:build integration

package repository

import (
	"context"
	"testing"
	"time"

	"git.subcult.tv/subculture-collective/clpr/internal/search"
	"git.subcult.tv/subculture-collective/clpr/internal/testutil"
	"github.com/google/uuid"
)

func TestWatchHistoryPagesReachEveryClipOnce(t *testing.T) {
	pool := testutil.SetupTestDB(t)
	testutil.TruncateTables(t, pool, "watch_history", "clips", "users")
	ctx := context.Background()
	repo := NewWatchHistoryRepository(pool)
	clips := NewClipRepository(pool)
	viewer := insertAuditTestUser(t, pool)

	want := map[uuid.UUID]bool{}
	for range 5 {
		clip := createAuditTestClip(t, clips, "watched", "history", "history", time.Now(), nil, nil)
		if err := repo.RecordWatchProgress(ctx, viewer, clip.ID, 5, 30, "test"); err != nil {
			t.Fatal(err)
		}
		want[clip.ID] = true
	}
	// The same moment for all of them, so only the tie-break keeps the pages apart.
	if _, err := pool.Exec(ctx, `UPDATE watch_history SET watched_at = NOW() WHERE user_id = $1`, viewer); err != nil {
		t.Fatal(err)
	}

	for offset, size := range map[int]int{0: 2, 2: 2, 4: 1, 6: 0} {
		page, err := repo.GetWatchHistory(ctx, viewer, "all", 2, offset)
		if err != nil {
			t.Fatal(err)
		}
		if len(page) != size {
			t.Fatalf("offset %d: got %d entries, want %d", offset, len(page), size)
		}
		for _, entry := range page {
			if !want[entry.ClipID] {
				t.Fatalf("offset %d repeats clip %s", offset, entry.ClipID)
			}
			delete(want, entry.ClipID)
		}
	}
	if len(want) != 0 {
		t.Fatalf("no page has %v", want)
	}
}

func TestClearUserSearchHistory(t *testing.T) {
	pool := testutil.SetupTestDB(t)
	testutil.TruncateTables(t, pool, "search_queries", "users")
	ctx := context.Background()
	repo := search.NewRepository(pool)
	viewer, other := insertAuditTestUser(t, pool), insertAuditTestUser(t, pool)
	for _, query := range []string{"one", "two", "one", "three"} {
		for _, user := range []uuid.UUID{viewer, other} {
			if err := repo.TrackSearch(ctx, &user, query, 1); err != nil {
				t.Fatal(err)
			}
		}
	}
	remaining := func(user uuid.UUID) int {
		history, err := repo.GetUserSearchHistory(ctx, user, 20)
		if err != nil {
			t.Fatal(err)
		}
		return len(history)
	}

	if err := repo.ClearUserSearchHistory(ctx, viewer, "one"); err != nil {
		t.Fatal(err)
	}
	if got := remaining(viewer); got != 2 {
		t.Fatalf("clearing one query left %d searches, want 2", got)
	}
	if err := repo.ClearUserSearchHistory(ctx, viewer, ""); err != nil {
		t.Fatal(err)
	}
	if got := remaining(viewer); got != 0 {
		t.Fatalf("clearing everything left %d searches", got)
	}
	if got := remaining(other); got != 4 {
		t.Fatalf("another person has %d searches left, want 4", got)
	}
}
