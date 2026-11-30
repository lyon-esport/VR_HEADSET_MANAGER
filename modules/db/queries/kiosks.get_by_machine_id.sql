-- The kiosk row of one PC, by the machine id its agent reports (at most one:
-- partial unique index ux_kiosks_machine_id). Legacy column names.
SELECT CAST(id AS TEXT)   AS ID,
       name               AS Name,
       ip_address         AS IPAddress,
       CAST(port AS TEXT) AS Port,
       pushed_url         AS PushedURL,
       last_pushed_at     AS LastPushedAt,
       machine_id         AS MachineId
FROM kiosks
WHERE machine_id = @machine_id AND machine_id <> '';
