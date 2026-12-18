package main

import (
	"context"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
)

// Explicit projections keep new columns, secrets, shared payloads, third-party
// correspondence and private moderator notes out of the subject's archive.
var sections = map[string]string{
	"profile":          "SELECT username,display_name,email,twitch_id,avatar_url,bio,social_links,created_at,last_login_at,account_type,watch_history_enabled FROM users WHERE id=$1",
	"settings":         "SELECT profile_visibility,show_karma_publicly FROM user_settings WHERE user_id=$1",
	"preferences":      "SELECT favorite_games,preferred_categories,preferred_tags,onboarding_completed FROM user_preferences WHERE user_id=$1",
	"consent":          "SELECT essential,functional,analytics,advertising,consent_date,expires_at FROM user_cookie_consents WHERE user_id=$1",
	"delivery":         "SELECT in_app_enabled,email_enabled,email_digest,notify_marketing,notify_streamer_digest FROM notification_preferences WHERE user_id=$1",
	"authorization":    "SELECT twitch_username,scopes,created_at,expires_at FROM twitch_auth WHERE user_id=$1",
	"mfa":              "SELECT enabled,enrolled_at FROM user_mfa WHERE user_id=$1",
	"devices":          "SELECT device_name,trusted_at,expires_at,last_used_at FROM mfa_trusted_devices WHERE user_id=$1",
	"comments":         "SELECT clip_id,content,created_at,updated_at FROM comments WHERE user_id=$1",
	"discussions":      "SELECT title,content,created_at FROM community_discussions WHERE user_id=$1",
	"replies":          "SELECT content,created_at FROM community_discussion_comments WHERE user_id=$1",
	"memberships":      "SELECT community_id,role,joined_at FROM community_members WHERE user_id=$1",
	"submissions":      "SELECT twitch_clip_id,custom_title,submission_reason,status,created_at FROM clip_submissions WHERE user_id=$1",
	"requests":         "SELECT category,subject,message,created_at FROM contact_messages WHERE user_id=$1",
	"searches":         "SELECT query,created_at FROM search_queries WHERE user_id=$1",
	"history":          "SELECT clip_id,progress_seconds,duration_seconds,completed,watched_at FROM watch_history WHERE user_id=$1",
	"queue":            "SELECT clip_id,position,added_at FROM queue_items WHERE user_id=$1",
	"favorites":        "SELECT clip_id,created_at FROM favorites WHERE user_id=$1",
	"votes":            "SELECT clip_id,vote_type,created_at FROM votes WHERE user_id=$1",
	"comment_votes":    "SELECT comment_id,vote_type,created_at FROM comment_votes WHERE user_id=$1",
	"discussion_votes": "SELECT discussion_id,comment_id,vote_type,created_at FROM community_discussion_votes WHERE user_id=$1",
	"playlists":        "SELECT id,title,description,visibility,created_at FROM playlists WHERE user_id=$1",
	"feeds":            "SELECT id,name,description,created_at FROM feeds WHERE user_id=$1",
	"games":            "SELECT game_id,followed_at FROM game_follows WHERE user_id=$1",
	"stream_sessions":  "SELECT started_at,ended_at,watch_duration_seconds FROM stream_sessions WHERE user_id=$1",
	"subscriptions":    "SELECT tier,status,created_at,current_period_end FROM subscriptions WHERE user_id=$1",
	"badges":           "SELECT badge_id,awarded_at FROM user_badges WHERE user_id=$1",
	"creator_accounts": "SELECT display_name,slug,created_at FROM creator_accounts WHERE owner_user_id=$1",
	"appeals":          "SELECT reason,status,created_at FROM moderation_appeals WHERE user_id=$1",
	"reports":          "SELECT reason,description,created_at FROM reports WHERE reporter_id=$1",
	"room_messages":    "SELECT message_text,detected_at FROM streamer_clip_room_items WHERE twitch_user_id=(SELECT twitch_id FROM users WHERE id=$1)",
}

// Stream one consistent snapshot. Publish only after a successful commit and
// close. A hard link refuses to replace any existing destination, even a symlink.
func export(ctx context.Context, tx pgx.Tx, id uuid.UUID, dest string) error {
	f, err := os.CreateTemp(filepath.Dir(dest), ".account-*.tmp")
	if err != nil {
		return err
	}
	defer os.Remove(f.Name())
	defer f.Close()
	enc := json.NewEncoder(f)
	for section, sql := range sections {
		rows, err := tx.Query(ctx, "SELECT row_to_json(item) FROM ("+sql+") item", id)
		if err != nil {
			return fmt.Errorf("export %s: %w", section, err)
		}
		for rows.Next() {
			var data json.RawMessage
			if err = rows.Scan(&data); err != nil {
				rows.Close()
				return err
			}
			if err = enc.Encode(struct {
				Section string          `json:"section"`
				Data    json.RawMessage `json:"data"`
			}{section, data}); err != nil {
				rows.Close()
				return err
			}
		}
		if err = rows.Err(); err != nil {
			return fmt.Errorf("export %s: %w", section, err)
		}
	}
	if err = tx.Commit(ctx); err != nil {
		return err
	}
	if err = f.Close(); err != nil {
		return err
	}
	return os.Link(f.Name(), dest)
}
