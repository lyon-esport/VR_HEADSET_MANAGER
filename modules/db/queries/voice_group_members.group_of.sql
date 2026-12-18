-- The group a headset is in (no row when it is in none).
SELECT group_id FROM voice_group_members WHERE headset_id = @headset_id;
