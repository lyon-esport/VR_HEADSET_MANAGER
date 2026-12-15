-- The live link of one accessory to the headset that reports it now
-- (migration 013). The accessory row must exist (accessory.upsert first). The
-- trigger set samples the battery into accessory_history when it changed.
INSERT INTO headset_accessory (headset_id, accessory_id, connected, battery, zones, source, last_seen)
VALUES (@headset_id, @accessory_id, @connected, @battery, @zones, @source, @last_seen)
ON CONFLICT(headset_id, accessory_id) DO UPDATE SET
    connected = excluded.connected,
    battery   = excluded.battery,
    zones     = excluded.zones,
    source    = excluded.source,
    last_seen = excluded.last_seen;