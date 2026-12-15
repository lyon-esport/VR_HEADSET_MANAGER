-- ==================================================================
-- VR HEADSET MANAGER - haptic accessories (migration 013)
--
-- The OpenHaptic Bridge (OHB) app on a headset lists the Bluetooth haptic
-- accessories paired to it (bHaptics vest and sleeves, ProTube ProVolver...)
-- with their battery. An accessory is a DEVICE of its own: it can be moved
-- from one headset to another, so it is keyed by its hardware id and not by
-- the headset that reports it.
--
--   * accessory: the registry, ONE row per device, keyed by its hardware id
--     (brand:BTADDRESS for bHaptics, brand:serial for ProTube, the OHB id
--     otherwise). Never deleted by the monitor: a device seen once stays
--     known, with the headset it was last connected to (last_headset_id,
--     NULL when that headset was removed).
--       name     = the friendly name shown everywhere. Filled from OHB.
--       ohb_name = the last name OHB reported. When OHB reports a name that
--                  differs from ohb_name, name follows it (last change wins);
--                  otherwise name is kept, so a name edited in VRHM stays
--                  until the name in OHB changes (accessory.upsert).
--
--   * headset_accessory: the LIVE link, one row per device per headset that
--     reports it now (connected flag, battery, zones). A headset whose OHB is
--     unreachable, or that is offline, has no row.
--
--   * accessory_history: the battery samples of a device, keyed by device and
--     time, with the headset that reported each sample (NULL once removed).
--     It follows the device across headsets and survives a headset removal
--     (unlike metric_history, which cascades on headsets). Sampled by a
--     trigger on the live link, numeric values only, same update-then-insert
--     shape as migration 006 (SQLite ignores a conflict clause inside a
--     trigger body). Pruned with the metric retention (accessory.history_prune).
--
-- Change counter: an accessory write (registry or link) bumps the
-- 'headset_status' counter, because the live status cache and the SSE
-- 'headset_status' event are what the pages already follow.
--
-- ASCII only.
-- ==================================================================

CREATE TABLE IF NOT EXISTS accessory (
    accessory_id    TEXT    NOT NULL PRIMARY KEY,
    brand           TEXT    NOT NULL DEFAULT '',
    type            TEXT    NOT NULL DEFAULT 'unknown',
    model           TEXT    NOT NULL DEFAULT '',
    serial          TEXT    NOT NULL DEFAULT '',
    name            TEXT    NOT NULL DEFAULT '',
    ohb_name        TEXT    NOT NULL DEFAULT '',
    first_seen      TEXT    NOT NULL,
    last_seen       TEXT    NOT NULL,
    last_headset_id INTEGER REFERENCES headsets(id) ON DELETE SET NULL
) WITHOUT ROWID;

CREATE TABLE IF NOT EXISTS headset_accessory (
    headset_id   INTEGER NOT NULL REFERENCES headsets(id) ON DELETE CASCADE,
    accessory_id TEXT    NOT NULL REFERENCES accessory(accessory_id) ON DELETE CASCADE,
    connected    INTEGER NOT NULL DEFAULT 0 CHECK (connected IN (0,1)),
    battery      INTEGER CHECK (battery IS NULL OR (battery BETWEEN 0 AND 100)),
    zones        TEXT    NOT NULL DEFAULT '',
    source       TEXT    NOT NULL DEFAULT '',
    last_seen    TEXT    NOT NULL,
    PRIMARY KEY (headset_id, accessory_id)
) WITHOUT ROWID;

CREATE INDEX IF NOT EXISTS ix_headset_accessory_acc ON headset_accessory(accessory_id);

CREATE TABLE IF NOT EXISTS accessory_history (
    accessory_id TEXT    NOT NULL REFERENCES accessory(accessory_id) ON DELETE CASCADE,
    ts           TEXT    NOT NULL,
    value        REAL    NOT NULL,
    headset_id   INTEGER REFERENCES headsets(id) ON DELETE SET NULL,
    PRIMARY KEY (accessory_id, ts)
) WITHOUT ROWID;

CREATE INDEX IF NOT EXISTS ix_accessory_history_ts ON accessory_history(ts);

-- ---- change counter (headset_status) ------------------------------

CREATE TRIGGER trg_accessory_reg_ins AFTER INSERT ON accessory
BEGIN
    UPDATE db_versions SET version = version + 1 WHERE name = 'headset_status';
END;
CREATE TRIGGER trg_accessory_reg_upd AFTER UPDATE ON accessory
BEGIN
    UPDATE db_versions SET version = version + 1 WHERE name = 'headset_status';
END;
CREATE TRIGGER trg_accessory_reg_del AFTER DELETE ON accessory
BEGIN
    UPDATE db_versions SET version = version + 1 WHERE name = 'headset_status';
END;
CREATE TRIGGER trg_accessory_ins AFTER INSERT ON headset_accessory
BEGIN
    UPDATE db_versions SET version = version + 1 WHERE name = 'headset_status';
END;
CREATE TRIGGER trg_accessory_upd AFTER UPDATE ON headset_accessory
BEGIN
    UPDATE db_versions SET version = version + 1 WHERE name = 'headset_status';
END;
CREATE TRIGGER trg_accessory_del AFTER DELETE ON headset_accessory
BEGIN
    UPDATE db_versions SET version = version + 1 WHERE name = 'headset_status';
END;

-- ---- battery history (per device) ---------------------------------

CREATE TRIGGER trg_accessory_battery_ins
AFTER INSERT ON headset_accessory
WHEN NEW.battery IS NOT NULL
BEGIN
    UPDATE accessory_history
       SET value = CAST(NEW.battery AS REAL), headset_id = NEW.headset_id
     WHERE accessory_id = NEW.accessory_id
       AND ts = strftime('%Y-%m-%dT%H:%M:%SZ','now');

    INSERT INTO accessory_history(accessory_id, ts, value, headset_id)
    SELECT NEW.accessory_id, strftime('%Y-%m-%dT%H:%M:%SZ','now'), CAST(NEW.battery AS REAL), NEW.headset_id
     WHERE NOT EXISTS (SELECT 1 FROM accessory_history
                        WHERE accessory_id = NEW.accessory_id
                          AND ts = strftime('%Y-%m-%dT%H:%M:%SZ','now'));
END;

CREATE TRIGGER trg_accessory_battery_upd
AFTER UPDATE OF battery ON headset_accessory
WHEN NEW.battery IS NOT NULL AND NEW.battery IS NOT OLD.battery
BEGIN
    UPDATE accessory_history
       SET value = CAST(NEW.battery AS REAL), headset_id = NEW.headset_id
     WHERE accessory_id = NEW.accessory_id
       AND ts = strftime('%Y-%m-%dT%H:%M:%SZ','now');

    INSERT INTO accessory_history(accessory_id, ts, value, headset_id)
    SELECT NEW.accessory_id, strftime('%Y-%m-%dT%H:%M:%SZ','now'), CAST(NEW.battery AS REAL), NEW.headset_id
     WHERE NOT EXISTS (SELECT 1 FROM accessory_history
                        WHERE accessory_id = NEW.accessory_id
                          AND ts = strftime('%Y-%m-%dT%H:%M:%SZ','now'));
END;
