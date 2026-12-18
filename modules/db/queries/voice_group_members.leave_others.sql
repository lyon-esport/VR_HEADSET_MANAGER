-- Take a headset out of every group but @group_id (one group per headset, migration 014).
DELETE FROM voice_group_members WHERE headset_id = @headset_id AND group_id <> @group_id;
