-- Display order for a new group: after the last one.
SELECT COALESCE(MAX(sort_order), 0) + 1 FROM voice_groups;
