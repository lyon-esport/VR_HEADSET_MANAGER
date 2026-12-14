-- The device registry: every haptic accessory ever seen, with the headset it
-- was last connected to (NULL when unknown or removed), the number of headsets
-- that report it now, and its last battery sample.
SELECT a.accessory_id AS Id, a.brand AS Brand, a.type AS Type, a.model AS Model,
       a.serial AS Serial, a.name AS Name, a.ohb_name AS OhbName,
       a.first_seen AS FirstSeen, a.last_seen AS LastSeen, a.last_headset_id AS LastHeadsetId,
       (SELECT COUNT(*) FROM headset_accessory l WHERE l.accessory_id = a.accessory_id) AS LiveCount,
       (SELECT h.value FROM accessory_history h WHERE h.accessory_id = a.accessory_id
         ORDER BY h.ts DESC LIMIT 1) AS LastBattery
FROM accessory a
ORDER BY a.brand, a.name COLLATE NOCASE, a.accessory_id;