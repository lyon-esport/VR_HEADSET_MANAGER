-- Every membership with the headset name, groups then headsets in display order.
SELECT m.group_id, m.headset_id, h.name AS headset_name
FROM voice_group_members m
JOIN headsets h ON h.id = m.headset_id
ORDER BY m.group_id, h.sort_order, h.id;
