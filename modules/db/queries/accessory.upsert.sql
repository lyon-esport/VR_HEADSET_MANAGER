-- One haptic accessory in the device registry (migration 013), keyed by its
-- hardware id. Called for every accessory a headset reports, before its live
-- link (accessory.link_upsert).
--
-- Friendly name rule (last change wins):
--   * a new device takes the name OHB reports;
--   * when OHB reports a name that differs from the last one it reported
--     (ohb_name), name follows it;
--   * otherwise name is kept, so a name edited in VRHM (accessory.rename)
--     stays until the name in OHB changes.
-- An empty OHB name never erases anything. model / serial keep their last
-- non-empty value. last_headset_id moves to the reporting headset when the
-- device is connected to it (or was never placed yet).
INSERT INTO accessory (accessory_id, brand, type, model, serial, name, ohb_name,
                       first_seen, last_seen, last_headset_id)
VALUES (@accessory_id, @brand, @type, @model, @serial, @ohb_name, @ohb_name,
        @last_seen, @last_seen, @headset_id)
ON CONFLICT(accessory_id) DO UPDATE SET
    brand    = CASE WHEN excluded.brand  <> '' THEN excluded.brand  ELSE accessory.brand  END,
    type     = CASE WHEN excluded.type   <> '' THEN excluded.type   ELSE accessory.type   END,
    model    = CASE WHEN excluded.model  <> '' THEN excluded.model  ELSE accessory.model  END,
    serial   = CASE WHEN excluded.serial <> '' THEN excluded.serial ELSE accessory.serial END,
    name     = CASE WHEN excluded.ohb_name <> '' AND excluded.ohb_name <> accessory.ohb_name
                    THEN excluded.ohb_name ELSE accessory.name END,
    ohb_name = CASE WHEN excluded.ohb_name <> '' THEN excluded.ohb_name ELSE accessory.ohb_name END,
    last_seen = excluded.last_seen,
    last_headset_id = CASE WHEN @connected = 1 OR accessory.last_headset_id IS NULL
                           THEN excluded.last_headset_id ELSE accessory.last_headset_id END;