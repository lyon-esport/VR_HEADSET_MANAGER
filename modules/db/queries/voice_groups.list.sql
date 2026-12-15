-- Every voice group in display order.
SELECT id, name, color, sort_order, created_at
FROM voice_groups
ORDER BY sort_order, id;
