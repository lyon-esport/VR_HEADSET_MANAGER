-- Remove every member of a group (first step of a replace).
DELETE FROM voice_group_members WHERE group_id = @group_id;
