-- ==================================================================
-- VR HEADSET MANAGER - one voice group per headset (migration 014)
--
-- Migration 012 let a headset be in several voice groups. The operators work
-- with teams, and a player is in one team only: a headset now belongs to at
-- most ONE group, and moving it to another group takes it out of the old one.
--
--   * Existing duplicates: the most recently added membership is kept (the
--     highest rowid; a group saved as a whole re-adds its members, so it
--     counts as the latest). The memberships removed are copied into
--     voice_group_members_dropped, which modules\voice_ptt.ps1 logs once
--     (Write-VoiceGroupMembershipReport) and then empties.
--   * ux_voice_members_headset makes the rule hold in the database: a second
--     group for the same headset is refused. It replaces the plain reverse
--     lookup index of 012.
--
-- ASCII only.
-- ==================================================================

CREATE TABLE IF NOT EXISTS voice_group_members_dropped (
    group_id   INTEGER NOT NULL,
    headset_id INTEGER NOT NULL,
    dropped_at TEXT    NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ','now'))
);

INSERT INTO voice_group_members_dropped (group_id, headset_id)
SELECT m.group_id, m.headset_id
FROM voice_group_members m
WHERE m.rowid < (SELECT MAX(k.rowid) FROM voice_group_members k WHERE k.headset_id = m.headset_id);

DELETE FROM voice_group_members
WHERE rowid < (SELECT MAX(k.rowid) FROM voice_group_members k WHERE k.headset_id = voice_group_members.headset_id);

DROP INDEX IF EXISTS ix_voice_members_headset;
CREATE UNIQUE INDEX IF NOT EXISTS ux_voice_members_headset ON voice_group_members(headset_id);
