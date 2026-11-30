-- 1 when this address, or this machine id, is denylisted from agent-report
-- auto-add. An empty machine id never matches.
SELECT COUNT(*) FROM kiosk_autoadd_ignore
 WHERE ip_address = @ip_address
    OR (@machine_id <> '' AND machine_id = @machine_id);
