-- One haptic accessory of a headset (migration 012). The trigger set samples
-- the battery into metric_history ('acc:<accessory_id>') when it changed.
INSERT INTO headset_accessory (headset_id, accessory_id, brand, type, name, model, serial,
                               connected, battery, zones, source, last_seen)
VALUES (@headset_id, @accessory_id, @brand, @type, @name, @model, @serial,
        @connected, @battery, @zones, @source, @last_seen)
ON CONFLICT(headset_id, accessory_id) DO UPDATE SET
    brand     = excluded.brand,
    type      = excluded.type,
    name      = excluded.name,
    model     = excluded.model,
    serial    = excluded.serial,
    connected = excluded.connected,
    battery   = excluded.battery,
    zones     = excluded.zones,
    source    = excluded.source,
    last_seen = excluded.last_seen;
