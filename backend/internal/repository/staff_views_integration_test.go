//go:build integration

package repository

import (
	"context"
	"testing"
	"time"

	"git.subcult.tv/subculture-collective/clpr/internal/models"
	"git.subcult.tv/subculture-collective/clpr/internal/testutil"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgxpool"
	"github.com/stretchr/testify/require"
)

func insertStaffViewUser(t *testing.T, pool *pgxpool.Pool, name string) uuid.UUID {
	t.Helper()
	id := uuid.New()
	_, err := pool.Exec(context.Background(), `INSERT INTO users (id, twitch_id, username, display_name) VALUES ($1, $2, $3, $3)`, id, uuid.NewString(), name)
	require.NoError(t, err)
	return id
}

func insertStaffViewClip(t *testing.T, pool *pgxpool.Pool, title string) uuid.UUID {
	t.Helper()
	id := uuid.New()
	_, err := pool.Exec(context.Background(), `INSERT INTO clips (id, twitch_clip_id, twitch_clip_url, embed_url, title, creator_name, broadcaster_name, created_at)
		VALUES ($1, $2, 'https://clips.twitch.tv/x', 'https://clips.twitch.tv/embed?clip=x', $3, 'creator', 'broadcaster', NOW())`, id, id.String(), title)
	require.NoError(t, err)
	return id
}

// Staff decide on a report from what was reported, so it comes with the report.
func TestReportsSayWhatWasReported(t *testing.T) {
	ctx := context.Background()
	pool := testutil.SetupTestDB(t)
	defer testutil.CleanupTestDB(t, pool)
	testutil.TruncateTables(t, pool, "reports", "comments", "clips", "users")

	reporter, author := insertStaffViewUser(t, pool, "reporter"), insertStaffViewUser(t, pool, "author")
	clip, comment := insertStaffViewClip(t, pool, "The clip"), uuid.New()
	_, err := pool.Exec(ctx, `INSERT INTO comments (id, clip_id, user_id, content, is_removed) VALUES ($1, $2, $3, 'Buy this', true)`, comment, clip, author)
	require.NoError(t, err)

	repo := NewReportRepository(pool)
	report := func(kind string, id uuid.UUID) models.Report {
		t.Helper()
		made := &models.Report{ID: uuid.New(), ReporterID: reporter, ReportableType: kind, ReportableID: id, Reason: "spam", Status: "pending", CreatedAt: time.Now()}
		require.NoError(t, repo.CreateReport(ctx, made))
		listed, total, err := repo.ListReports(ctx, "pending", kind, 1, 10)
		require.NoError(t, err)
		require.Equal(t, 1, total)
		single, err := repo.GetReportByID(ctx, made.ID)
		require.NoError(t, err)
		related, err := repo.GetReportsByReportable(ctx, id, kind)
		require.NoError(t, err)
		require.Equal(t, []models.Report{*single}, listed)
		require.Equal(t, listed, related)
		require.Equal(t, "reporter", *single.ReporterUsername)
		return *single
	}
	text := func(s string) *string { return &s }

	require.Equal(t, &models.ReportSubject{ClipID: &clip, ClipTitle: text("The clip")}, report("clip", clip).Subject)
	require.Equal(t, &models.ReportSubject{UserID: &author, Username: text("author")}, report("user", author).Subject)
	require.Equal(t, &models.ReportSubject{
		UserID: &author, Username: text("author"), ClipID: &clip, ClipTitle: text("The clip"), Comment: text("Buy this"), IsRemoved: true,
	}, report("comment", comment).Subject)

	_, err = pool.Exec(ctx, `DELETE FROM clips WHERE id = $1`, clip)
	require.NoError(t, err)
	listed, _, err := repo.ListReports(ctx, "", "clip", 1, 10)
	require.NoError(t, err)
	require.Nil(t, listed[0].Subject)
}

func TestAuditLogsNameThePersonTheyAreAbout(t *testing.T) {
	ctx := context.Background()
	pool := testutil.SetupTestDB(t)
	defer testutil.CleanupTestDB(t, pool)
	testutil.TruncateTables(t, pool, "moderation_audit_logs", "users")

	moderator, target := insertStaffViewUser(t, pool, "moderator"), insertStaffViewUser(t, pool, "target")
	repo := NewAuditLogRepository(pool)
	for _, kind := range []string{"user", "clip"} {
		require.NoError(t, repo.Create(ctx, &models.ModerationAuditLog{Action: "ban", EntityType: kind, EntityID: target, ModeratorID: moderator}))
		logs, total, err := repo.List(ctx, AuditLogFilters{EntityType: kind}, 1, 10)
		require.NoError(t, err)
		require.Equal(t, 1, total)
		single, err := repo.GetByID(ctx, logs[0].ID)
		require.NoError(t, err)
		require.Equal(t, single.TargetUsername, logs[0].TargetUsername)
		if kind == "user" {
			require.Equal(t, "target", *single.TargetUsername)
		} else {
			require.Nil(t, single.TargetUsername)
		}
	}
}

func TestNewWebhookKnowsWhenItWasMade(t *testing.T) {
	ctx := context.Background()
	pool := testutil.SetupTestDB(t)
	defer testutil.CleanupTestDB(t, pool)
	testutil.TruncateTables(t, pool, "webhook_subscriptions", "users")

	webhook := &models.WebhookSubscription{
		ID: uuid.New(), UserID: insertStaffViewUser(t, pool, "webhook-owner"), URL: "https://example.com/hook", Secret: "secret",
		Events: []string{"clip.approved"}, IsActive: true, TargetType: "generic",
	}
	require.NoError(t, NewOutboundWebhookRepository(pool).CreateSubscription(ctx, webhook))
	require.False(t, webhook.CreatedAt.IsZero() || webhook.UpdatedAt.IsZero())
}
