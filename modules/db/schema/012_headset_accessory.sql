-- ==================================================================
-- VR HEADSET MANAGER - haptic accessories per headset (migration 012)
--
-- The OpenHaptic Bridge (OHB) app on a headset lists the Bluetooth haptic
-- accessories paired to it (bHaptics vest and sleeves, ProTube ProVolver...)
-- with their battery. headset_accessory holds the CURRENT set per headset, fed
-- by the monitor from the companion push or from OHB over ADB. A headset whose
-- OHB is unreachable, or that is offline, has no row; the history stays.
--
-- Additive: one table, no change to headset_status or its views.
--
--   * Change counter: an accessory write bumps the 'headset_status' counter
--     (no counter of its own), because the live status cache and the SSE
--     'headset_status' event are what the pages already follow.
--
--   * History: the metric 'acc:<accessory_id>' in metric_history, sampled by a
--     trigger on INSERT and on UPDATE OF battery, numeric values only, same
--     update-then-insert shape as migration 006 (SQLite ignores a conflict
--     clause inside a trigger body). Pruned by the existing metric.prune.
--
-- last_seen is the time of the last write of the row (the monitor writes the
-- set only when it changed). source is 'companion' or 'adb'.
--
-- ASCII only.
-- ==================================================================

CREATE TABLE IF NOT EXISTS headset_accessory (
    headset_id   INTEGER NOT NULL REFERENCES headsets(id) ON DELETE CASCADE,
    accessory_id TEXT    NOT NULL,
    brand        TEXT    NOT NULL DEFAULT '',
    type         TEXT    NOT NULL DEFAULT 'unknown',
    name         TEXT    NOT NULL DEFAULT '',
    model        TEXT    NOT NULL DEFAULT '',
    serial       TEXT    NOT NULL DEFAULT '',
    connected    INTEGER NOT NULL DEFAULT 0 CHECK (connected IN (0,1)),
    battery      INTEGER CHECK (battery IS NULL OR (battery BETWEEN 0 AND 100)),
    zones        TEXT    NOT NULL DEFAULT '',
    source       TEXT    NOT NULL DEFAULT '',
    last_seen    TEXT    NOT NULL,
    PRIMARY KEY (headset_id, accessory_id)
) WITHOUT ROWID;

-- ---- change counter (headset_status) ------------------------------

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

-- ---- battery history ----------------------------------------------

CREATE TRIGGER trg_accessory_battery_ins
AFTER INSERT ON headset_accessory
WHEN NEW.battery IS NOT NULL
BEGIN
    UPDATE metric_history
       SET value = CAST(NEW.battery AS REAL)
     WHERE headset_id = NEW.headset_id AND metric = 'acc:' || NEW.accessory_id
       AND ts = strftime('%Y-%m-%dT%H:%M:%SZ','now');

    INSERT INTO metric_history(headset_id, metric, ts, value)
    SELECT NEW.headset_id, 'acc:' || NEW.accessory_id, strftime('%Y-%m-%dT%H:%M:%SZ','now'),
           CAST(NEW.battery AS REAL)
     WHERE NOT EXISTS (SELECT 1 FROM metric_history
                        WHERE headset_id = NEW.headset_id AND metric = 'acc:' || NEW.accessory_id
                          AND ts = strftime('%Y-%m-%dT%H:%M:%SZ','now'));
END;

CREATE TRIGGER trg_accessory_battery_upd
AFTER UPDATE OF battery ON headset_accessory
WHEN NEW.battery IS NOT NULL AND NEW.battery IS NOT OLD.battery
BEGIN
    UPDATE metric_history
       SET value = CAST(NEW.battery AS REAL)
     WHERE headset_id = NEW.headset_id AND metric = 'acc:' || NEW.accessory_id
       AND ts = strftime('%Y-%m-%dT%H:%M:%SZ','now');

    INSERT INTO metric_history(headset_id, metric, ts, value)
    SELECT NEW.headset_id, 'acc:' || NEW.accessory_id, strftime('%Y-%m-%dT%H:%M:%SZ','now'),
           CAST(NEW.battery AS REAL)
     WHERE NOT EXISTS (SELECT 1 FROM metric_history
                        WHERE headset_id = NEW.headset_id AND metric = 'acc:' || NEW.accessory_id
                          AND ts = strftime('%Y-%m-%dT%H:%M:%SZ','now'));
END;
