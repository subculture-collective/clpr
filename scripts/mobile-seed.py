#!/usr/bin/env python3
"""Prints SQL that fills the disposable database of mobile-backend.sh.

Clips are read from clpr.tv's public API. Accounts, comments, playlists and the
rest are made up. Fixed identifiers make repeated runs safe.
"""
import json
import urllib.request
import uuid

SITE = "https://clpr.tv/api/v1/"
STREAMER = "71092938"  # The channel that mobile-streamer owns.


def get(path):
    # The edge refuses Python's default client name.
    request = urllib.request.Request(SITE + path, headers={"User-Agent": "clpr-mobile-seed"})
    with urllib.request.urlopen(request, timeout=30) as response:
        return json.load(response)


def q(value):
    if value is None:
        return "NULL"
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, (int, float)):
        return str(value)
    return "'" + str(value).replace("'", "''") + "'"


def insert(table, columns, rows, conflict="DO NOTHING"):
    if rows:
        values = ",\n".join("(" + ",".join(row) + ")" for row in rows)
        print(f"INSERT INTO {table} ({columns}) VALUES\n{values}\nON CONFLICT {conflict};")


def ident(name):
    return q(uuid.uuid5(uuid.NAMESPACE_URL, "clpr-mobile/" + name))


clips = {}
for path in ("clips?sort=hot&limit=100", "clips?sort=top&timeframe=week&limit=100",
             f"clips?broadcaster_id={STREAMER}&sort=new&limit=30"):
    for clip in get(path)["data"]:
        clips[clip["id"]] = clip
clips = list(clips.values())

users = [
    ("mobile-viewer", "Mobile Viewer", "user", "mobile-viewer", 120),
    ("mobile-friend", "Mobile Friend", "user", "mobile-friend", 45),
    ("mobile-streamer", "Mobile Streamer", "user", STREAMER, 300),
    ("mobile-mod", "Mobile Moderator", "moderator", "mobile-mod", 900),
    ("mobile-admin", "Mobile Admin", "admin", "mobile-admin", 2000),
]
print("BEGIN;")
insert("users", "id,twitch_id,username,display_name,role,karma_points,bio,created_at,moderator_scope", [
    (ident(name), q(twitch), q(name), q(display), q(role), str(karma), q(f"I'm the {display} test account."),
     "now() - interval '90 days'", q("site" if role == "moderator" else None))
    for name, display, role, twitch, karma in users
])
fields = ["id", "twitch_clip_id", "twitch_clip_url", "embed_url", "title", "creator_name", "creator_id",
          "broadcaster_name", "broadcaster_id", "game_id", "game_name", "language", "thumbnail_url", "duration",
          "view_count", "created_at", "is_nsfw"]
insert("clips", ",".join(fields), [tuple(q(clip.get(field)) for field in fields) for clip in clips])
print("UPDATE clips SET hot_score = view_count / power(extract(epoch FROM now() - created_at) / 3600 + 2, 1.5), "
      "trending_score = view_count / power(extract(epoch FROM now() - created_at) / 3600 + 2, 1.2);")
insert("games", "twitch_game_id,name,slug", [
    (q(game), q(name), q("game-" + game))
    for game, name in {clip["game_id"]: clip["game_name"] for clip in clips if clip.get("game_name")}.items()
])

ids = [q(clip["id"]) for clip in clips]
topics = ["gaming", "reactions-commentary", "irl-travel", "culture-drama"]
for index, clip in enumerate(ids[:80]):
    print(f"INSERT INTO clip_topics (clip_id,topic_id,source,confidence) SELECT {clip},id,'manual',0.9 "
          f"FROM categories WHERE slug={q(topics[index % len(topics)])} ON CONFLICT DO NOTHING;")
insert("tags", "id,name,slug,usage_count", [
    (ident("tag/" + slug), q(name), q(slug), "0")
    for slug, name in (("funny", "Funny"), ("fail", "Fail"), ("clutch", "Clutch"), ("lang/en", "Language: English"))
], "(slug) DO NOTHING")
for index, clip in enumerate(ids[:60]):
    slug = ("funny", "fail", "clutch")[index % 3]
    print(f"INSERT INTO clip_tags (clip_id,tag_id) SELECT {clip},id FROM tags WHERE slug IN ({q(slug)},'lang/en') "
          "ON CONFLICT DO NOTHING;")
print("UPDATE tags SET usage_count = (SELECT count(*) FROM clip_tags WHERE tag_id = tags.id);")

viewer, friend, streamer = ident("mobile-viewer"), ident("mobile-friend"), ident("mobile-streamer")
texts = ["The timing on this is **perfect**.", "I watched it live and still laughed.",
         "Does anyone know what happened next?", "Best clip of the week. See [the rules](https://clpr.tv/community-rules)."]
comments = []
for index in range(30):
    clip, author = ids[index % 3], (friend, streamer, viewer)[index % 3]
    comments.append((ident(f"comment/{index}"), clip, author, "NULL", q(texts[index % 4] + f" ({index + 1})"),
                     f"now() - interval '{index + 1} hours'"))
insert("comments", "id,clip_id,user_id,parent_comment_id,content,created_at", comments)
insert("comments", "id,clip_id,user_id,parent_comment_id,content,created_at", [
    (ident("reply/1"), ids[0], viewer, ident("comment/0"), q("Agreed, I replayed it four times."), "now() - interval '30 minutes'"),
    (ident("reply/2"), ids[0], friend, ident("reply/1"), q("Only four?"), "now() - interval '20 minutes'"),
])
playlists = [
    ("Late night laughs", viewer, "public", ids[0:12]), ("Private picks", viewer, "private", ids[12:18]),
    ("Friend's favorites", friend, "public", ids[18:48]), ("Empty for now", viewer, "private", []),
]
for title, owner, visibility, members in playlists:
    playlist = ident("playlist/" + title)
    insert("playlists", "id,user_id,title,description,visibility", [
        (playlist, owner, q(title), q(f"{len(members)} clips to test with."), q(visibility))])
    print(f"DELETE FROM playlist_items WHERE playlist_id={playlist};")
    insert("playlist_items", "playlist_id,clip_id,order_index",
           [(playlist, clip, str(position)) for position, clip in enumerate(members)])
insert("favorites", "user_id,clip_id", [(viewer, clip) for clip in ids[5:35]])
insert("user_follows", "follower_id,following_id", [(friend, viewer), (viewer, friend)])
insert("broadcaster_follows", "user_id,broadcaster_id,broadcaster_name", [(viewer, q(STREAMER), q("xQc"))])
insert("notifications", "id,user_id,type,title,message,link,is_read,created_at,source_user_id", [
    (ident("notification/1"), viewer, q("reply"), q("Mobile Friend replied to your comment"), q("Only four?"),
     q("/clip/" + clips[0]["id"]), "false", "now() - interval '20 minutes'", friend),
    (ident("notification/2"), viewer, q("user_followed"), q("New follower"), q("Mobile Friend followed you"),
     q("/user/mobile-friend"), "false", "now() - interval '2 hours'", friend),
    (ident("notification/3"), viewer, q("submission_approved"), q("Clip approved"), q("Your clip is live."),
     q("/clip/" + clips[1]["id"]), "true", "now() - interval '3 days'", "NULL"),
])
series = ident("countdown-series")
insert("countdown_series", "id,slug,name,size,enabled", [(series, q("overall"), q("Overall"), "10", "true")])
for days in range(3):
    edition = ident(f"countdown/{days}")
    insert("countdown_editions", "id,series_id,edition_date,status,window_start,window_end", [
        (edition, series, f"current_date - {days}", "'rendered'", f"current_date - {days + 1}", f"current_date - {days}")
    ], "(id) DO UPDATE SET edition_date = excluded.edition_date")
    insert("countdown_edition_clips", "edition_id,edition_date,position,clip_id,view_velocity", [
        (edition, f"current_date - {days}", str(position), ids[days * 10 + position], str(100 - position))
        for position in range(1, 11)])
print("COMMIT;")
