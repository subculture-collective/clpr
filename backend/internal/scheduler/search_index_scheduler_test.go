package scheduler

import (
	"context"
	"errors"
	"fmt"
	"maps"
	"slices"
	"testing"
	"time"

	"git.subcult.tv/subculture-collective/clpr/internal/models"
	"git.subcult.tv/subculture-collective/clpr/internal/services"
	"github.com/google/uuid"
)

func testClipID(n int) uuid.UUID {
	return uuid.MustParse(fmt.Sprintf("00000000-0000-0000-0000-%012d", n))
}

type fakeSearchStore struct {
	clips   []int // public clip numbers in ID order
	hidden  []int
	windows []time.Duration
	err     error
}

func (f *fakeSearchStore) TrySchedulerLock(context.Context, string) (func(), bool, error) {
	return func() {}, true, nil
}

func (f *fakeSearchStore) ListClipsToIndex(_ context.Context, after uuid.UUID, limit int, window time.Duration) ([]models.Clip, error) {
	if window > 0 {
		f.windows = append(f.windows, window)
	}
	var out []models.Clip
	for _, n := range f.clips {
		if id := testClipID(n); id.String() > after.String() && len(out) < limit {
			out = append(out, models.Clip{ID: id})
		}
	}
	return out, f.err
}

func (f *fakeSearchStore) ListNonPublicClipIDs(context.Context) ([]uuid.UUID, error) {
	var out []uuid.UUID
	for _, n := range f.hidden {
		out = append(out, testClipID(n))
	}
	return out, nil
}

func (f *fakeSearchStore) ListUsersToIndex(context.Context, uuid.UUID, int) ([]models.User, error) {
	return nil, nil
}

func (f *fakeSearchStore) ListTagsToIndex(context.Context, uuid.UUID, int) ([]models.Tag, error) {
	return nil, nil
}

func (f *fakeSearchStore) ListGamesToIndex(context.Context) ([]models.GameSearchResult, error) {
	return []models.GameSearchResult{{ID: "509658", Name: "Just Chatting", ClipCount: 1}}, nil
}

// fakeSearchIndex applies the writer's contract to in-memory indices.
type fakeSearchIndex struct {
	docs map[string]map[string]bool
	err  error
}

func (f *fakeSearchIndex) BulkIndexClips(_ context.Context, clips []models.Clip) error {
	for _, c := range clips {
		f.docs["clips"][c.ID.String()] = true
	}
	return f.err
}

func (f *fakeSearchIndex) DeleteClips(_ context.Context, ids []uuid.UUID) error {
	for _, id := range ids {
		delete(f.docs["clips"], id.String())
	}
	return f.err
}

func (f *fakeSearchIndex) ReplaceRange(_ context.Context, index, after string, final bool, docs []services.SearchDocument) error {
	for id := range f.docs[index] {
		if id > after && (final || id <= docs[len(docs)-1].ID) {
			delete(f.docs[index], id)
		}
	}
	for _, d := range docs {
		f.docs[index][d.ID] = true
	}
	return f.err
}

func newFakeSearchIndex() *fakeSearchIndex {
	return &fakeSearchIndex{docs: map[string]map[string]bool{"clips": {}, "users": {"kept": true}, "tags": {}, "games": {"stale": true}}}
}

func TestSearchIndexScheduler_IndexMatchesDatabase(t *testing.T) {
	for _, clips := range [][]int{{1, 2, 3, 4, 5}, {2, 4, 6, 8}} { // a short last page and a full one
		store := &fakeSearchStore{clips: clips}
		index := newFakeSearchIndex()
		for n := range 10 { // clips deleted from the database since the last sweep
			index.docs["clips"][testClipID(n).String()] = true
		}
		s := NewSearchIndexScheduler(store, index, time.Minute, time.Hour)
		s.batch, s.pause = 2, 0
		s.RunOnce(context.Background())

		var want []string
		for _, n := range clips {
			want = append(want, testClipID(n).String())
		}
		if got := slices.Sorted(maps.Keys(index.docs["clips"])); !slices.Equal(got, want) {
			t.Fatalf("clips = %v, want %v", got, want)
		}
		if len(index.docs["games"]) != 1 || !index.docs["games"]["509658"] {
			t.Fatalf("games = %v", index.docs["games"])
		}
		if !index.docs["users"]["kept"] {
			t.Fatal("an empty table must not empty its index")
		}
	}
}

func TestSearchIndexScheduler_SyncsChangesBetweenSweeps(t *testing.T) {
	store := &fakeSearchStore{clips: []int{1, 2}}
	index := newFakeSearchIndex()
	s := NewSearchIndexScheduler(store, index, time.Minute, time.Hour)
	s.RunOnce(context.Background())
	swept := s.lastSweep
	store.clips, store.hidden = []int{2, 3}, []int{1}
	s.RunOnce(context.Background())
	if s.lastSweep != swept {
		t.Fatal("swept again before the sweep interval")
	}
	want := []string{testClipID(2).String(), testClipID(3).String()}
	if got := slices.Sorted(maps.Keys(index.docs["clips"])); !slices.Equal(got, want) {
		t.Fatalf("clips = %v, want %v", got, want)
	}
	if last := store.windows[len(store.windows)-1]; last < searchIndexOverlap || last > searchIndexOverlap+time.Minute {
		t.Fatalf("second sync looked back %v", last)
	}
}

func TestSearchIndexScheduler_FailureIsRetriedFromTheLastSuccess(t *testing.T) {
	store := &fakeSearchStore{clips: []int{1}}
	index := newFakeSearchIndex()
	s := NewSearchIndexScheduler(store, index, time.Minute, time.Hour)
	index.err = errors.New("search is down")
	s.RunOnce(context.Background())
	if !s.lastSync.IsZero() || !s.lastSweep.IsZero() {
		t.Fatal("a failed run was recorded as done")
	}
	index.err = nil
	s.RunOnce(context.Background())
	if s.lastSync.IsZero() || s.lastSweep.IsZero() {
		t.Fatal("the next run did not catch up")
	}
}
