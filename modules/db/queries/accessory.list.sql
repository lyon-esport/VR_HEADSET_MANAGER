-- Every haptic accessory of every headset, for the live-status endpoints.
-- zones is the comma-joined text stored by accessory.upsert; battery is NULL
-- when the accessory reports no level.
SELECT headset_id AS HeadsetId, accessory_id AS Id, brand AS Brand, type AS Type,
       name AS Name, model AS Model, serial AS Serial, connected AS Connected,
       battery AS Battery, zones AS Zones
FROM headset_accessory
ORDER BY headset_id, brand, name COLLATE NOCASE, accessory_id;
