-- Memberships removed by migration 014 (a headset that was in several groups), not yet logged.
SELECT d.group_id, d.headset_id, d.dropped_at,
       COALESCE(g.name, '') AS group_name, COALESCE(h.name, '') AS headset_name,
       COALESCE((SELECT kg.name FROM voice_group_members k JOIN voice_groups kg ON kg.id = k.group_id WHERE k.headset_id = d.headset_id), '') AS kept_group_name
FROM voice_group_members_dropped d
LEFT JOIN voice_groups g ON g.id = d.group_id
LEFT JOIN headsets h ON h.id = d.headset_id
ORDER BY d.headset_id, d.group_id;
