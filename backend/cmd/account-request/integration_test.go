//go:build integration

package main

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"git.subcult.tv/subculture-collective/clpr/config"
	"git.subcult.tv/subculture-collective/clpr/internal/repository"
	"git.subcult.tv/subculture-collective/clpr/internal/services"
	"git.subcult.tv/subculture-collective/clpr/internal/testutil"
	jwtpkg "git.subcult.tv/subculture-collective/clpr/pkg/jwt"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
)

func TestMain(m *testing.M) { os.Exit(testutil.RunWithDatabase(m, "account_request")) }

func TestAccountRequest(t *testing.T) {
	ctx := context.Background()
	db := testutil.SetupTestDB(t)
	cfg := testutil.DatabaseConfig()
	t.Setenv("PGHOST", cfg.Host)
	t.Setenv("PGPORT", cfg.Port)
	t.Setenv("PGUSER", cfg.User)
	t.Setenv("PGPASSWORD", cfg.Password)
	t.Setenv("PGDATABASE", cfg.Name)
	t.Setenv("PGSSLMODE", cfg.SSLMode)
	sql := func(q string) { t.Helper(); _, err := db.Exec(ctx, q); require.NoError(t, err) }
	sql("TRUNCATE users, clips CASCADE")
	sql(`INSERT INTO users(id,username,twitch_id,email) VALUES (md5('subject')::uuid,'fixture_subject','10000001','private@example.invalid'),(md5('peer')::uuid,'fixture_peer','10000002','peer@example.invalid');
 INSERT INTO clips(id,twitch_clip_id,twitch_clip_url,embed_url,title,creator_name,broadcaster_name,created_at,view_count)
 VALUES (md5('clip')::uuid,'test','https://clips.twitch.tv/test','https://clips.twitch.tv/embed','test','tester','sample',now(),100);
 INSERT INTO comments(id,clip_id,user_id,content) VALUES (md5('root')::uuid,md5('clip')::uuid,md5('subject')::uuid,'original');
 INSERT INTO comments(id,clip_id,user_id,content,parent_comment_id) VALUES (md5('reply')::uuid,md5('clip')::uuid,md5('peer')::uuid,'peer-only reply',md5('root')::uuid);
 INSERT INTO contact_messages(user_id,email,category,subject,message,ip_address) VALUES(md5('subject')::uuid,'private@example.invalid','account','test','support request','192.0.2.1');
 INSERT INTO communities(id,name,slug,owner_id) VALUES (md5('club')::uuid,'Example','example',md5('subject')::uuid);
 INSERT INTO community_members(community_id,user_id) VALUES (md5('club')::uuid,md5('peer')::uuid);
 INSERT INTO refresh_tokens(user_id,token_hash,expires_at) VALUES (md5('subject')::uuid,md5('fixture'),now()+interval '1 hour');
 INSERT INTO twitch_auth(user_id,twitch_user_id,twitch_username,access_token,refresh_token,expires_at) VALUES (md5('subject')::uuid,'10000001','fixture_subject','never-export-access','never-export-refresh',now()+interval '1 hour');
 INSERT INTO comment_suspension_history(user_id,suspended_by,suspension_type,reason) VALUES (md5('peer')::uuid,md5('subject')::uuid,'warning','private moderation note');`)
	var id uuid.UUID
	require.NoError(t, db.QueryRow(ctx, "SELECT id FROM users WHERE twitch_id='10000001'").Scan(&id))
	planReq := request{action: "plan", user: id.String(), twitch: "10000001", database: cfg.Name}
	require.NoError(t, execute(ctx, planReq))
	wrong := planReq
	wrong.twitch = "10000002"
	require.Error(t, execute(ctx, wrong))
	wrong = planReq
	wrong.database = "another"
	require.Error(t, execute(ctx, wrong))
	exp := planReq
	exp.action = "export"
	exp.output = filepath.Join(t.TempDir(), "data.jsonl")
	require.NoError(t, execute(ctx, exp))
	require.Error(t, execute(ctx, exp), "never replace a previous archive")
	info, err := os.Stat(exp.output)
	require.NoError(t, err)
	require.Equal(t, os.FileMode(0600), info.Mode().Perm())
	data, err := os.ReadFile(exp.output)
	require.NoError(t, err)
	require.Contains(t, string(data), "original")
	require.Contains(t, string(data), "support request")
	for _, field := range []string{"peer-only", "peer@example", "never-export", "private moderation", "token_hash", "refresh_token", "access_token"} {
		require.NotContains(t, string(data), field)
	}
	erase := planReq
	erase.action = "erase"
	erase.confirm = true
	require.Error(t, execute(ctx, erase), "community needs an owner")
	sql("UPDATE communities SET owner_id=md5('peer')::uuid WHERE id=md5('club')::uuid")
	key, _, err := jwtpkg.GenerateRSAKeyPair()
	require.NoError(t, err)
	manager, err := jwtpkg.NewManager(key)
	require.NoError(t, err)
	token, err := manager.GenerateAccessToken(id, "user")
	require.NoError(t, err)
	auth := services.NewAuthService(&config.Config{}, repository.NewUserRepository(db), repository.NewRefreshTokenRepository(db), nil, manager)
	_, err = auth.GetUserFromToken(ctx, token)
	require.NoError(t, err)

	// An error on the final statement must also restore earlier credential changes.
	sql("ALTER TABLE users ADD CONSTRAINT simulate_failure CHECK (NOT is_banned)")
	require.Error(t, execute(ctx, erase))
	var n int
	require.NoError(t, db.QueryRow(ctx, "SELECT count(*) FROM twitch_auth WHERE user_id=$1", id).Scan(&n))
	require.Equal(t, 1, n)
	sql("ALTER TABLE users DROP CONSTRAINT simulate_failure")
	// A trigger can suppress a write without returning a database error.
	sql(`CREATE FUNCTION skip_closure() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RETURN NULL; END $$`)
	for _, target := range []struct{ op, table string }{{"UPDATE", "users"}, {"DELETE", "refresh_tokens"}, {"DELETE", "twitch_auth"}} {
		sql("CREATE TRIGGER suppress_write BEFORE " + target.op + " ON " + target.table + " FOR EACH ROW EXECUTE FUNCTION skip_closure()")
		require.Error(t, execute(ctx, erase), target.table)
		sql("DROP TRIGGER suppress_write ON " + target.table)
		require.NoError(t, db.QueryRow(ctx, "SELECT count(*) FROM twitch_auth WHERE user_id=$1", id).Scan(&n))
		require.Equal(t, 1, n)
	}
	sql("DROP FUNCTION skip_closure()")
	require.NoError(t, execute(ctx, erase))
	_, err = auth.GetUserFromToken(ctx, token)
	require.ErrorIs(t, err, services.ErrUserBanned)
	require.Error(t, execute(ctx, erase), "cannot apply twice to an identifier that no longer matches")
	var ok bool
	require.NoError(t, db.QueryRow(ctx, `SELECT
 NOT EXISTS(SELECT FROM twitch_auth WHERE user_id=$1) AND NOT EXISTS(SELECT FROM refresh_tokens WHERE user_id=$1)
 AND NOT EXISTS(SELECT FROM contact_messages WHERE email='private@example.invalid')
 AND EXISTS(SELECT FROM users WHERE id=$1 AND twitch_id IS NULL AND email IS NULL AND username<>'fixture_subject' AND is_banned)
 AND EXISTS(SELECT FROM comments WHERE user_id=$1 AND content='[deleted]')
 AND EXISTS(SELECT FROM comments WHERE user_id=md5('peer')::uuid AND content='peer-only reply' AND parent_comment_id=md5('root')::uuid)
 AND EXISTS(SELECT FROM community_members WHERE user_id=md5('peer')::uuid)
 AND EXISTS(SELECT FROM comment_suspension_history WHERE suspended_by=$1)`, id).Scan(&ok))
	require.True(t, ok)
}

// Changes to the account data surface must update the operator inventory.
func TestAccountRequestInventory(t *testing.T) {
	db := testutil.SetupTestDB(t)
	contents, err := os.ReadFile("inventory.tsv")
	require.NoError(t, err)
	inventory := map[string]string{}
	for _, line := range strings.Split(strings.TrimSpace(string(contents)), "\n")[1:] {
		fields := strings.Split(line, "\t")
		require.Len(t, fields, 3)
		require.NotContains(t, inventory, fields[0])
		require.Contains(t, []string{"remove", "redact", "resolve", "cascade", "case", "review", "keep"}, fields[2])
		inventory[fields[0]] = fields[1]
	}
	rows, err := db.Query(context.Background(), `SELECT t.tablename, COALESCE(string_agg(a.attname,',' ORDER BY a.attname COLLATE "C"),'')
 FROM pg_tables t
 LEFT JOIN pg_constraint c ON c.conrelid=format('public.%I',t.tablename)::regclass AND c.contype='f' AND c.confrelid='public.users'::regclass
 LEFT JOIN pg_attribute a ON a.attrelid=c.conrelid AND a.attnum=ANY(c.conkey)
 WHERE t.schemaname='public' GROUP BY t.tablename`)
	require.NoError(t, err)
	defer rows.Close()
	actual := map[string]string{}
	for rows.Next() {
		var name, columns string
		require.NoError(t, rows.Scan(&name, &columns))
		actual[name] = columns
	}
	require.NoError(t, rows.Err())
	require.Equal(t, inventory, actual)
}
