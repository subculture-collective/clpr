package services

import (
	"context"
	"log"
	"sync"
	"time"

	"github.com/google/uuid"
)

// viewFlushInterval is how often buffered clip views are written.
const viewFlushInterval = 2 * time.Second

// viewCounter buffers clip views in memory and writes each clip's total once
// per flush, so a popular clip costs one UPDATE per interval instead of one per
// view. Views buffered when the process stops are lost.
type viewCounter struct {
	mu      sync.Mutex
	pending map[uuid.UUID]*pendingViews
	start   sync.Once
}

type pendingViews struct {
	count     int64
	creatorID *string
}

func (v *viewCounter) record(s *ClipService, clipID uuid.UUID, creatorID *string) {
	v.mu.Lock()
	if v.pending == nil {
		v.pending = make(map[uuid.UUID]*pendingViews)
	}
	p := v.pending[clipID]
	if p == nil {
		p = &pendingViews{creatorID: creatorID}
		v.pending[clipID] = p
	}
	p.count++
	v.mu.Unlock()

	v.start.Do(func() {
		go func() {
			ticker := time.NewTicker(viewFlushInterval)
			defer ticker.Stop()
			for range ticker.C {
				v.flush(context.Background(), s)
			}
		}()
	})
}

// flush writes the buffered views and sends a notification for every view
// milestone a clip passed.
func (v *viewCounter) flush(ctx context.Context, s *ClipService) {
	v.mu.Lock()
	batch := v.pending
	v.pending = nil
	v.mu.Unlock()

	for clipID, p := range batch {
		writeCtx, cancel := context.WithTimeout(ctx, 10*time.Second)
		newCount, err := s.clipRepo.AddViewCount(writeCtx, clipID, p.count)
		if err != nil {
			log.Printf("failed to record %d views for clip %s: %v", p.count, clipID, err)
			cancel()
			continue
		}
		if p.creatorID != nil && s.notificationService != nil {
			for _, m := range crossedViewMilestones(newCount-p.count, newCount) {
				_ = s.notificationService.NotifyClipViewThreshold(writeCtx, clipID, m, *p.creatorID)
			}
		}
		cancel()
	}
}

// crossedViewMilestones returns the milestones in (before, after].
func crossedViewMilestones(before, after int64) []int64 {
	var crossed []int64
	for _, m := range clipViewMilestones {
		if before < m && m <= after {
			crossed = append(crossed, m)
		}
	}
	return crossed
}
