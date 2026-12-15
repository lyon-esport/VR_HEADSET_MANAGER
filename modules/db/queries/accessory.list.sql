-- Every haptic accessory every headset reports now, with its registry data
-- (friendly name, OHB name), for the live-status endpoints. zones is the
-- comma-joined text stored by accessory.link_upsert; battery is NULL when the
-- accessory reports no level.
SELECT l.headset_id AS HeadsetId, a.accessory_id AS Id, a.brand AS Brand, a.type AS Type,
       a.name AS Name, a.ohb_name AS OhbName, a.model AS Model, a.serial AS Serial,
       l.connected AS Connected, l.battery AS Battery, l.zones AS Zones
FROM headset_accessory l
JOIN accessory a ON a.accessory_id = l.accessory_id
ORDER BY l.headset_id, a.brand, a.name COLLATE NOCASE, a.accessory_id;