-- Migration: Index clips.broadcaster_name and clips.title
-- Description: GetBroadcasterByName filters clips by broadcaster_name and the
-- clip search uses title ILIKE '%x%'; both scanned the whole table.
-- Plain CREATE INDEX (no CONCURRENTLY): the migration runner applies each file as
-- one multi-statement command, which CONCURRENTLY cannot run in.

CREATE INDEX IF NOT EXISTS idx_clips_broadcaster_name
ON clips(broadcaster_name);

CREATE INDEX IF NOT EXISTS idx_clips_title_trgm
ON clips USING gin (title gin_trgm_ops);
