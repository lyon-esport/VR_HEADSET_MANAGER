-- ==================================================================
-- VR HEADSET MANAGER - voice groups for push to talk (migration 012)
--
-- The operator talks to a headset, a group of headsets or everybody
-- (modules\voice_ptt.ps1). A group is a named, coloured set of headsets
-- chosen by the operator (a team, a room, a game session).
--
-- Design points:
--   * voice_groups.name is UNIQUE and case-insensitive.
--   * A headset may belong to several groups: voice_group_members is a pure
--     many-to-many link, primary key (group_id, headset_id).
--   * Both foreign keys are ON DELETE CASCADE: deleting a group or removing a
--     headset from the registry removes the link rows, nothing else to clean.
--   * sort_order carries the display order of the groups in the UI.
--   * The change counter 'voice_groups' follows the 001/004/008 pattern and is
--     bumped by BOTH tables (one trigger per operation), so a page polling the
--     counter sees a rename, a colour change or a membership change.
--
-- ASCII only.
-- ==================================================================

CREATE TABLE IF NOT EXISTS voice_groups (
    id         INTEGER PRIMARY KEY,
    name       TEXT    NOT NULL UNIQUE COLLATE NOCASE,
    color      TEXT    NOT NULL DEFAULT '#3b82f6',
    sort_order INTEGER NOT NULL DEFAULT 0,
    created_at TEXT    NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ','now'))
);

CREATE TABLE IF NOT EXISTS voice_group_members (
    group_id   INTEGER NOT NULL REFERENCES voice_groups(id) ON DELETE CASCADE,
    headset_id INTEGER NOT NULL REFERENCES headsets(id)     ON DELETE CASCADE,
    PRIMARY KEY (group_id, headset_id)
);

-- Reverse lookup (which groups is this headset in) and the Remove-Headset cascade.
CREATE INDEX IF NOT EXISTS ix_voice_members_headset ON voice_group_members(headset_id);

INSERT OR IGNORE INTO db_versions(name) VALUES ('voice_groups');

CREATE TRIGGER IF NOT EXISTS trg_voice_groups_ins AFTER INSERT ON voice_groups
BEGIN
    UPDATE db_versions SET version = version + 1 WHERE name = 'voice_groups';
END;

CREATE TRIGGER IF NOT EXISTS trg_voice_groups_upd AFTER UPDATE ON voice_groups
BEGIN
    UPDATE db_versions SET version = version + 1 WHERE name = 'voice_groups';
END;

CREATE TRIGGER IF NOT EXISTS trg_voice_groups_del AFTER DELETE ON voice_groups
BEGIN
    UPDATE db_versions SET version = version + 1 WHERE name = 'voice_groups';
END;

CREATE TRIGGER IF NOT EXISTS trg_voice_members_ins AFTER INSERT ON voice_group_members
BEGIN
    UPDATE db_versions SET version = version + 1 WHERE name = 'voice_groups';
END;

CREATE TRIGGER IF NOT EXISTS trg_voice_members_upd AFTER UPDATE ON voice_group_members
BEGIN
    UPDATE db_versions SET version = version + 1 WHERE name = 'voice_groups';
END;

CREATE TRIGGER IF NOT EXISTS trg_voice_members_del AFTER DELETE ON voice_group_members
BEGIN
    UPDATE db_versions SET version = version + 1 WHERE name = 'voice_groups';
END;