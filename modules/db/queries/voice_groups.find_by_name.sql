-- The group holding a name (case-insensitive: the column is COLLATE NOCASE).
SELECT id, name
FROM voice_groups
WHERE name = @name;
