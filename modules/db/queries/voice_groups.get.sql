-- One voice group by id.
SELECT id, name, color, sort_order, created_at
FROM voice_groups
WHERE id = @id;
