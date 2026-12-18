-- Rejected submissions retain their history and can be submitted again.
-- Fail the migration on existing conflicts rather than choosing a winner.
CREATE UNIQUE INDEX idx_submissions_active_twitch_id
    ON clip_submissions (twitch_clip_id)
    WHERE source_type = 'twitch' AND status IN ('pending', 'approved');
