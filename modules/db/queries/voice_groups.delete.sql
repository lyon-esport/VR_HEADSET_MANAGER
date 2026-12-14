-- Delete a voice group; its member rows go by ON DELETE CASCADE.
DELETE FROM voice_groups WHERE id = @id;
