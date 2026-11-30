-- Record the machine id of one kiosk ('' forgets it).
UPDATE kiosks SET machine_id = @value WHERE id = @id;
