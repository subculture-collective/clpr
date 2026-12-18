//go:build integration

package services

import (
	"context"
	"errors"
	"testing"
	"time"

	"git.subcult.tv/subculture-collective/clpr/internal/repository"
	"git.subcult.tv/subculture-collective/clpr/internal/testutil"
	"github.com/google/uuid"
)

func TestSubmissionQuotaFromPostgres(t *testing.T) {
	pool := testutil.SetupTestDB(t)
	ctx := context.Background()
	id := uuid.New()
	name := "quota-" + id.String()[:12]
	if _, err := pool.Exec(ctx, "INSERT INTO users(id,twitch_id,username) VALUES($1,$2,$2)", id, name); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _, _ = pool.Exec(ctx, "DELETE FROM users WHERE id=$1", id) })

	// Eleven recent rows. The second oldest has to expire to get below ten.
	base := time.Now().UTC().Truncate(time.Second).Add(-50*time.Minute + 250*time.Millisecond)
	if _, err := pool.Exec(ctx, `INSERT INTO clip_submissions(user_id,twitch_clip_id,twitch_clip_url,created_at)
        SELECT $1, $2 || n, 'https://clips.twitch.tv/' || $2 || n, $3::timestamp + n * interval '1 minute'
        FROM generate_series(0,10) n`, id, name, base); err != nil {
		t.Fatal(err)
	}
	service := SubmissionService{submissionRepo: repository.NewSubmissionRepository(pool)}
	err := service.checkRateLimits(ctx, id)
	var limit *RateLimitError
	if !errors.As(err, &limit) || limit.RetryAfter != base.Add(61*time.Minute).Unix()+1 {
		t.Fatalf("expected hourly deadline at second oldest row plus an hour, got %#v", err)
	}
	if err := service.checkRateLimits(ctx, uuid.New()); err != nil {
		t.Fatalf("different user was blocked: %v", err)
	}
}
