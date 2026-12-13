-- Drop one accessory of a headset that left the reported set.
DELETE FROM headset_accessory WHERE headset_id = @headset_id AND accessory_id = @accessory_id;
