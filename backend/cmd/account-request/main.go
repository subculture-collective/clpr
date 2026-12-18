// Command account-request handles the database part of a verified privacy request.
// It never publishes a download or accepts a connection string on the command line.
package main

import (
	"context"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"os"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
)

type request struct {
	action, database, user, twitch, output string
	confirm                                bool
}

func main() {
	var r request
	flag.StringVar(&r.action, "action", "plan", "plan, export or erase")
	flag.StringVar(&r.database, "database", "", "expected database name")
	flag.StringVar(&r.user, "user", "", "verified account UUID")
	flag.StringVar(&r.twitch, "twitch", "", "verified Twitch user ID")
	flag.StringVar(&r.output, "output", "", "new private JSON Lines file for export")
	flag.BoolVar(&r.confirm, "confirm-erasure", false, "apply the reviewed database plan")
	flag.Parse()
	if !r.valid() || flag.NArg() != 0 {
		flag.Usage()
		os.Exit(2)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Minute)
	defer cancel()
	if err := execute(ctx, r); err != nil {
		// PostgreSQL diagnostics can contain data from the failing record.
		fmt.Fprintln(os.Stderr, "Account request failed. Check the database, identity and plan before retrying.")
		os.Exit(1)
	}
}

func (r request) valid() bool {
	id, err := uuid.Parse(r.user)
	return err == nil && id != uuid.Nil && id.String() == r.user && r.database != "" && r.twitch != "" &&
		((r.action == "plan" && !r.confirm && r.output == "") ||
			(r.action == "export" && !r.confirm && r.output != "") ||
			(r.action == "erase" && r.confirm && r.output == ""))
}

func execute(ctx context.Context, r request) error {
	if !r.valid() {
		return errors.New("invalid request")
	}
	conn, err := pgx.Connect(ctx, "")
	if err != nil {
		return err
	}
	defer conn.Close(context.Background())
	mode := pgx.ReadOnly
	if r.action == "erase" {
		mode = pgx.ReadWrite
	}
	tx, err := conn.BeginTx(ctx, pgx.TxOptions{IsoLevel: pgx.Serializable, AccessMode: mode})
	if err != nil {
		return err
	}
	defer tx.Rollback(context.Background())
	if _, err = tx.Exec(ctx, "SET LOCAL search_path = pg_catalog, public, pg_temp; SET LOCAL lock_timeout = '3s'"); err != nil {
		return err
	}
	lookup := "SELECT id FROM users WHERE id=$1 AND twitch_id=$2 AND current_database()=$3 AND account_status='active'"
	if r.action == "erase" {
		lookup += " FOR UPDATE"
	}
	var id uuid.UUID
	if err = tx.QueryRow(ctx, lookup, r.user, r.twitch, r.database).Scan(&id); err != nil {
		return err
	}

	if r.action == "export" {
		return export(ctx, tx, id, r.output)
	}
	counts := map[string]int64{}
	blockers := map[string]int64{}
	for _, step := range plan() {
		var n int64
		if err = tx.QueryRow(ctx, "SELECT count(*) FROM "+step.table+" WHERE "+step.where, id).Scan(&n); err != nil {
			return fmt.Errorf("count %s: %w", step.table, err)
		}
		if n > 0 {
			if step.statement == "" {
				blockers[step.table] = n
			} else {
				counts[step.table] = n
			}
		}
	}
	blocked := len(blockers) > 0
	if r.action == "plan" || blocked {
		if err = json.NewEncoder(os.Stdout).Encode(map[string]any{"blocked": blocked, "resolve_first": blockers, "rows": counts}); err != nil {
			return err
		}
		if blocked && r.action == "erase" {
			return errors.New("ownership or retention review required")
		}
		return nil
	}
	for _, step := range plan() {
		if step.statement == "" {
			continue
		}
		if _, err = tx.Exec(ctx, step.statement+" WHERE "+step.where, id); err != nil {
			return fmt.Errorf("apply %s: %w", step.table, err)
		}
	}
	// A trigger can suppress a write without raising a database error.
	// Verify the disabled identity and revocation before committing any changes.
	var closed bool
	if err = tx.QueryRow(ctx, `SELECT EXISTS (
		SELECT FROM users WHERE id=$1 AND is_banned AND twitch_id IS NULL AND email IS NULL
			AND device_token IS NULL AND avatar_url IS NULL AND bio IS NULL
			AND display_name='Deleted account' AND username ~ '^deleted_[0-9a-f]{32}$'
	) AND NOT EXISTS (SELECT FROM refresh_tokens WHERE user_id=$1)
	  AND NOT EXISTS (SELECT FROM twitch_auth WHERE user_id=$1)
	  AND NOT EXISTS (SELECT FROM user_mfa WHERE user_id=$1)
	  AND NOT EXISTS (SELECT FROM mfa_trusted_devices WHERE user_id=$1)
	  AND NOT EXISTS (SELECT FROM contact_messages WHERE user_id=$1)`, id).Scan(&closed); err != nil {
		return err
	}
	if !closed {
		return errors.New("account closure verification failed")
	}
	if err = tx.Commit(ctx); err != nil {
		return err
	}
	fmt.Println("Local account disabled and database changes committed. Complete the external checklist.")
	return nil
}

type change struct{ table, where, statement string }

// All SQL identifiers and predicates are fixed here. A missing statement blocks
// erasure until an operator resolves shared ownership, active billing or media.
func plan() []change {
	steps := []change{
		{"users", "id=$1 AND (role='admin' OR is_banned)", ""},
		{"creator_platform_accounts", "platform='twitch' AND platform_user_id=(SELECT twitch_id FROM users WHERE id=$1)", ""},
		{"communities", "owner_id=$1", ""},
		{"creator_accounts", "owner_user_id=$1", ""},
		{"streamer_clip_rooms", "owner_user_id=$1", ""},
		{"playlist_scripts", "created_by=$1", ""},
		{"stripe_subscriptions", "stripe_customer_id IN (SELECT stripe_customer_id FROM stripe_customers WHERE user_id=$1) AND status NOT IN ('canceled','incomplete_expired')", ""},
		{"subscriptions", "user_id=$1 AND status NOT IN ('canceled','cancelled','expired')", ""},
		{"playlists", "user_id=$1 AND (visibility IS DISTINCT FROM 'private' OR EXISTS (SELECT 1 FROM playlist_collaborators WHERE playlist_id=playlists.id) OR EXISTS (SELECT 1 FROM playlist_follows WHERE playlist_id=playlists.id AND user_id<>$1))", ""},
		{"feeds", "user_id=$1 AND (is_public OR EXISTS (SELECT 1 FROM feed_follows WHERE feed_id=feeds.id AND user_id<>$1))", ""},
		{"clip_submissions", "user_id=$1 AND (source_type<>'twitch' OR storage_key IS NOT NULL OR status='pending')", ""},
		{"export_requests", "user_id=$1 AND file_path IS NOT NULL", ""},
	}
	for _, t := range []string{
		"refresh_tokens", "twitch_auth", "user_mfa", "mfa_trusted_devices", "webhook_subscriptions",
		"broadcaster_feature_optins", "broadcaster_follows", "game_follows", "stream_follows", "stream_sessions", "streamer_digest_sends",
		"playlist_bookmarks", "playlist_follows", "playlist_likes", "playlist_collaborators", "playlists", "feed_follows", "feeds",
		"favorites", "votes", "comment_votes", "community_discussion_votes", "queue_items", "watch_history",
		"community_members", "community_moderators", "creator_moderators", "user_badges", "user_filter_presets",
		"email_unsubscribe_tokens", "email_logs", "email_notification_logs", "email_rate_limits", "contact_messages",
		"notifications", "notification_preferences", "user_settings", "user_preferences", "user_cookie_consents",
		"analytics_events", "application_logs", "events", "search_queries", "user_activity", "user_analytics", "user_stats",
		"karma_history", "trust_score_history", "export_requests", "account_deletions",
	} {
		steps = append(steps, change{t, "user_id=$1", "DELETE FROM " + t})
	}
	return append(steps,
		change{"user_follows", "follower_id=$1 OR following_id=$1", "DELETE FROM user_follows"},
		change{"user_blocks", "user_id=$1 OR blocked_user_id=$1", "DELETE FROM user_blocks"},
		change{"comments", "user_id=$1", "UPDATE comments SET content='[deleted]', is_edited=false"},
		change{"community_discussion_comments", "user_id=$1", "UPDATE community_discussion_comments SET content='[deleted]', is_edited=false"},
		change{"community_discussions", "user_id=$1", "UPDATE community_discussions SET title='[deleted]', content='[deleted]'"},
		change{"clips", "submitted_by_user_id=$1", "UPDATE clips SET submitted_by_user_id=NULL"},
		change{"clip_submissions", "user_id=$1", "UPDATE clip_submissions SET submission_reason=NULL, custom_title=NULL, broadcaster_name_override=NULL, original_filename=NULL"},
		change{"notifications", "source_user_id=$1", "UPDATE notifications SET source_user_id=NULL, title='Deleted account', message='[deleted]', link=NULL"},
		change{"streamer_clip_room_items", "twitch_user_id=(SELECT twitch_id FROM users WHERE id=$1)", "UPDATE streamer_clip_room_items SET twitch_user_id=NULL,twitch_username=NULL,twitch_message_id=NULL,message_text=NULL"},
		change{"mfa_audit_logs", "user_id=$1", "UPDATE mfa_audit_logs SET ip_address=NULL,user_agent=NULL,details=NULL"},
		change{"users", "id=$1", `UPDATE users SET username='deleted_'||replace(gen_random_uuid()::text,'-',''), display_name='Deleted account',
 twitch_id=NULL,email=NULL,avatar_url=NULL,bio=NULL,social_links='{}',device_token=NULL,device_platform=NULL,
 last_login_at=NULL,is_banned=true,is_verified=false,verified_at=NULL,role='user',account_type='member',
 moderator_scope=NULL,moderation_channels=NULL,moderation_started_at=NULL,watch_history_enabled=false,
 karma_points=0,follower_count=0,following_count=0,trust_score=0`})
}
