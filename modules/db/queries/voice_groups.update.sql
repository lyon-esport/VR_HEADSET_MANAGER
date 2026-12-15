-- Change the name, colour and display order of a voice group.
UPDATE voice_groups
SET name = @name, color = @color, sort_order = @sort_order
WHERE id = @id;
