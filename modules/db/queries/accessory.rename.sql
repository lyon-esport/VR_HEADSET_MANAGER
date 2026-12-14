-- Friendly name of one accessory, edited in VRHM. An empty name goes back to
-- the name OHB reported last. Kept until OHB reports a different name
-- (accessory.upsert). Returns the number of rows changed (0 = unknown id).
UPDATE accessory
   SET name = CASE WHEN @name = '' THEN ohb_name ELSE @name END
 WHERE accessory_id = @accessory_id;