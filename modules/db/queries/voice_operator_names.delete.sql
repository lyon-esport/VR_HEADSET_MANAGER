-- Remove one random operator name (any case).
DELETE FROM voice_operator_names WHERE name = @name COLLATE NOCASE;
