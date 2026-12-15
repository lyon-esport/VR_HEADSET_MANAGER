-- The headsets of one group as registry-style rows (ID, Name, IPAddress).
SELECT h.id AS ID, h.name AS Name, h.ip_address AS IPAddress
FROM voice_group_members m
JOIN headsets h ON h.id = m.headset_id
WHERE m.group_id = @group_id
ORDER BY h.sort_order, h.id;
