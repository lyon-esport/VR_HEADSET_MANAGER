-- Remove one headset from one group.
DELETE FROM voice_group_members WHERE group_id = @group_id AND headset_id = @headset_id;
