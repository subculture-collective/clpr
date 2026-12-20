package scheduler

import (
	"context"
	"time"

	"git.subcult.tv/subculture-collective/clpr/internal/models"
	"git.subcult.tv/subculture-collective/clpr/internal/services"
	"git.subcult.tv/subculture-collective/clpr/pkg/metrics"
	"git.subcult.tv/subculture-collective/clpr/pkg/utils"
	"github.com/google/uuid"
)

const (
	searchIndexSyncJobName  = "search_index_sync"
	searchIndexSweepJobName = "search_index_sweep"
	// searchIndexOverlap covers imports still uncommitted at the last sync.
	searchIndexOverlap = 5 * time.Minute
)

// SearchIndexStore reads what the search index should hold.
type SearchIndexStore interface {
	TrySchedulerLock(ctx context.Context, name string) (func(), bool, error)
	ListClipsToIndex(ctx context.Context, after uuid.UUID, limit int, importedWithin time.Duration) ([]models.Clip, error)
	ListNonPublicClipIDs(ctx context.Context) ([]uuid.UUID, error)
	ListUsersToIndex(ctx context.Context, after uuid.UUID, limit int) ([]models.User, error)
	ListTagsToIndex(ctx context.Context, after uuid.UUID, limit int) ([]models.Tag, error)
	ListGamesToIndex(ctx context.Context) ([]models.GameSearchResult, error)
}

// SearchIndexWriter changes the search index.
type SearchIndexWriter interface {
	BulkIndexClips(ctx context.Context, clips []models.Clip) error
	DeleteClips(ctx context.Context, ids []uuid.UUID) error
	ReplaceRange(ctx context.Context, index, after string, final bool, docs []services.SearchDocument) error
}

// SearchIndexScheduler keeps the search index matching the database (#1555).
// Every interval it adds newly imported clips and removes clips that stopped
// being public. Every sweepInterval, and at startup, it rewrites every
// document, which also picks up new votes, names, users and tags and drops
// deleted ones.
type SearchIndexScheduler struct {
	store         SearchIndexStore
	index         SearchIndexWriter
	interval      time.Duration
	sweepInterval time.Duration
	batch         int
	pause         time.Duration
	lastSync      time.Time
	lastSweep     time.Time
}

// NewSearchIndexScheduler creates the scheduler.
func NewSearchIndexScheduler(store SearchIndexStore, index SearchIndexWriter, interval, sweepInterval time.Duration) *SearchIndexScheduler {
	return &SearchIndexScheduler{
		store: store, index: index, interval: interval, sweepInterval: sweepInterval,
		batch: 500, pause: 200 * time.Millisecond,
	}
}

// Start runs until ctx is done.
func (s *SearchIndexScheduler) Start(ctx context.Context) {
	s.RunOnce(ctx)
	ticker := time.NewTicker(s.interval)
	defer ticker.Stop()
	for {
		select {
		case <-ticker.C:
			s.RunOnce(ctx)
		case <-ctx.Done():
			return
		}
	}
}

// RunOnce syncs recent changes, then sweeps the whole index when that is due.
func (s *SearchIndexScheduler) RunOnce(ctx context.Context) {
	release, locked, err := s.store.TrySchedulerLock(ctx, searchIndexSyncJobName)
	if err != nil {
		s.record(searchIndexSyncJobName, time.Now(), err)
		return
	}
	if !locked {
		metrics.JobExecutionTotal.WithLabelValues(searchIndexSyncJobName, "skipped").Inc()
		return
	}
	defer release()

	started := time.Now()
	err = s.syncRecent(ctx)
	s.record(searchIndexSyncJobName, started, err)
	if err != nil {
		return
	}
	s.lastSync = started

	if time.Since(s.lastSweep) < s.sweepInterval {
		return
	}
	started = time.Now()
	err = s.Sweep(ctx)
	s.record(searchIndexSweepJobName, started, err)
	if err == nil {
		s.lastSweep = started
	}
}

func (s *SearchIndexScheduler) record(job string, started time.Time, err error) {
	metrics.JobExecutionDuration.WithLabelValues(job).Observe(time.Since(started).Seconds())
	if err != nil {
		metrics.JobExecutionTotal.WithLabelValues(job, "failed").Inc()
		utils.Error("Updating the search index failed", err, map[string]interface{}{"job": job})
		return
	}
	metrics.JobExecutionTotal.WithLabelValues(job, "success").Inc()
	metrics.JobLastSuccessTimestamp.WithLabelValues(job).SetToCurrentTime()
}

func (s *SearchIndexScheduler) syncRecent(ctx context.Context) error {
	window := 24 * time.Hour
	if !s.lastSync.IsZero() {
		window = time.Since(s.lastSync) + searchIndexOverlap
	}
	after := uuid.Nil
	for {
		clips, err := s.store.ListClipsToIndex(ctx, after, s.batch, window)
		if err != nil {
			return err
		}
		if err := s.index.BulkIndexClips(ctx, clips); err != nil {
			return err
		}
		metrics.JobItemsProcessed.WithLabelValues(searchIndexSyncJobName, "success").Add(float64(len(clips)))
		if len(clips) < s.batch {
			break
		}
		after = clips[len(clips)-1].ID
	}
	// After the additions, so a clip hidden meanwhile is still removed.
	ids, err := s.store.ListNonPublicClipIDs(ctx)
	if err != nil {
		return err
	}
	return s.index.DeleteClips(ctx, ids)
}

// Sweep rewrites every document and removes the ones the database no longer
// has.
func (s *SearchIndexScheduler) Sweep(ctx context.Context) error {
	counts := map[string]interface{}{}
	steps := []struct {
		index string
		page  func(after uuid.UUID) ([]services.SearchDocument, uuid.UUID, error)
	}{
		{services.ClipsIndex, func(after uuid.UUID) ([]services.SearchDocument, uuid.UUID, error) {
			rows, err := s.store.ListClipsToIndex(ctx, after, s.batch, 0)
			return searchDocuments(rows, services.ClipSearchDocument), lastID(rows, func(c *models.Clip) uuid.UUID { return c.ID }), err
		}},
		{services.UsersIndex, func(after uuid.UUID) ([]services.SearchDocument, uuid.UUID, error) {
			rows, err := s.store.ListUsersToIndex(ctx, after, s.batch)
			return searchDocuments(rows, services.UserSearchDocument), lastID(rows, func(u *models.User) uuid.UUID { return u.ID }), err
		}},
		{services.TagsIndex, func(after uuid.UUID) ([]services.SearchDocument, uuid.UUID, error) {
			rows, err := s.store.ListTagsToIndex(ctx, after, s.batch)
			return searchDocuments(rows, services.TagSearchDocument), lastID(rows, func(t *models.Tag) uuid.UUID { return t.ID }), err
		}},
	}
	for _, step := range steps {
		n, err := s.sweepIndex(ctx, step.index, step.page)
		if err != nil {
			return err
		}
		counts[step.index] = n
	}

	games, err := s.store.ListGamesToIndex(ctx)
	if err != nil {
		return err
	}
	if len(games) > 0 {
		if err := s.index.ReplaceRange(ctx, services.GamesIndex, "", true, searchDocuments(games, services.GameSearchDocument)); err != nil {
			return err
		}
	}
	counts[services.GamesIndex] = len(games)
	utils.Info("Search index swept", counts)
	return nil
}

func (s *SearchIndexScheduler) sweepIndex(ctx context.Context, index string, page func(uuid.UUID) ([]services.SearchDocument, uuid.UUID, error)) (int, error) {
	total, after, from := 0, uuid.Nil, ""
	for {
		docs, last, err := page(after)
		if err != nil {
			return total, err
		}
		if total == 0 && len(docs) == 0 {
			// An empty table is a fresh or broken database; keep the index.
			return 0, nil
		}
		final := len(docs) < s.batch
		if err := s.index.ReplaceRange(ctx, index, from, final, docs); err != nil {
			return total, err
		}
		total += len(docs)
		metrics.JobItemsProcessed.WithLabelValues(searchIndexSweepJobName, "success").Add(float64(len(docs)))
		if final {
			return total, nil
		}
		after, from = last, last.String()
		select {
		case <-time.After(s.pause):
		case <-ctx.Done():
			return total, ctx.Err()
		}
	}
}

func searchDocuments[T any](rows []T, document func(*T) services.SearchDocument) []services.SearchDocument {
	docs := make([]services.SearchDocument, len(rows))
	for i := range rows {
		docs[i] = document(&rows[i])
	}
	return docs
}

func lastID[T any](rows []T, id func(*T) uuid.UUID) uuid.UUID {
	if len(rows) == 0 {
		return uuid.Nil
	}
	return id(&rows[len(rows)-1])
}
