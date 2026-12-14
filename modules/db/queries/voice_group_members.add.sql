-- Add a headset to a group (no-op when already a member or when the headset is unknown).
INSERT OR IGNORE INTO voice_group_members (group_id, headset_id)
SELECT @group_id, @headset_id
WHERE EXISTS (SELECT 1 FROM headsets WHERE id = @headset_id)
  AND EXISTS (SELECT 1 FROM voice_groups WHERE id = @group_id);
