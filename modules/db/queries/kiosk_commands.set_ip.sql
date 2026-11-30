-- Re-key the pending commands of a kiosk that moved to another address, so
-- its next report at the new address still collects them.
UPDATE kiosk_commands SET ip_address = @new_ip WHERE ip_address = @old_ip;
