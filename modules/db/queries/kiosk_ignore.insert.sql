-- Denylist one kiosk from agent-report auto-add, by address and, when known,
-- machine id. An existing row for the address gets the machine id filled in.
INSERT INTO kiosk_autoadd_ignore (ip_address, machine_id) VALUES (@ip_address, @machine_id)
ON CONFLICT(ip_address) DO UPDATE SET
    machine_id = CASE WHEN excluded.machine_id <> '' THEN excluded.machine_id ELSE kiosk_autoadd_ignore.machine_id END;
