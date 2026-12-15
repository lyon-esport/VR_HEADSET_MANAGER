-- The live links of every headset (headset id + accessory id only): what
-- Set-HeadsetAccessories diffs against before a write.
SELECT headset_id AS HeadsetId, accessory_id AS Id FROM headset_accessory;