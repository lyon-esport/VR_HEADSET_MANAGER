-- Drop the live link of one accessory to a headset that no longer reports it.
-- The device stays in the registry (accessory) with its history.
DELETE FROM headset_accessory WHERE headset_id = @headset_id AND accessory_id = @accessory_id;