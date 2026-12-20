package services

import (
	"slices"
	"testing"

	"git.subcult.tv/subculture-collective/clpr/internal/models"
	"github.com/google/uuid"
)

func TestFuseRankings(t *testing.T) {
	hits := make([]models.Clip, 6)
	clips := map[uuid.UUID]models.Clip{}
	for i := range hits {
		hits[i].ID = uuid.New()
		clips[hits[i].ID] = models.Clip{ID: hits[i].ID, Title: string(rune('a' + i))}
	}
	titles := func(distances map[uuid.UUID]float64) string {
		out := ""
		for _, clip := range fuseRankings(hits, clips, distances) {
			out += clip.Title
		}
		return out
	}
	if got := titles(nil); got != "abcdef" {
		t.Fatalf("without embeddings = %s, want text order with every clip", got)
	}
	// Meaning reorders neighbors; "a" has no embedding and stays first.
	if got := titles(map[uuid.UUID]float64{hits[1].ID: 0.9, hits[2].ID: 0.5, hits[3].ID: 0.1}); got[0] != 'a' || len(got) != 6 {
		t.Fatalf("partly embedded = %s, want all six with a first", got)
	}
	// The last text match is the closest in meaning: it moves up, but not past
	// the best text matches.
	if got := titles(map[uuid.UUID]float64{hits[0].ID: 0.2, hits[1].ID: 0.3, hits[2].ID: 0.4, hits[3].ID: 0.5, hits[4].ID: 0.6, hits[5].ID: 0.1}); got != "abcfde" {
		t.Fatalf("embedded = %s, want abcfde", got)
	}
	delete(clips, hits[0].ID) // hidden since it was indexed
	if got := titles(nil); got != "bcdef" {
		t.Fatalf("hidden hit = %s", got)
	}
}

func TestPageOf(t *testing.T) {
	items := []int{1, 2, 3, 4, 5}
	for _, tc := range []struct {
		offset int
		want   []int
	}{{0, []int{1, 2}}, {2, []int{3, 4}}, {4, []int{5}}, {6, []int{}}} {
		if got := pageOf(items, tc.offset, 2); !slices.Equal(got, tc.want) || got == nil {
			t.Fatalf("offset %d = %v, want %v", tc.offset, got, tc.want)
		}
	}
}

func TestHybridPoolFitsOneTextQuery(t *testing.T) {
	if limit := DefaultSearchLimits().MaxResultSize; hybridPool > limit {
		t.Fatalf("pool of %d is cut to %d, which leaves later pages empty", hybridPool, limit)
	}
}
