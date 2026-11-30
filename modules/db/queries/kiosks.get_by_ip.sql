-- The kiosk row holding one address, with its machine id. Legacy column names.
SELECT CAST(id AS TEXT)   AS ID,
       name               AS Name,
       ip_address         AS IPAddress,
       CAST(port AS TEXT) AS Port,
       pushed_url         AS PushedURL,
       last_pushed_at     AS LastPushedAt,
       machine_id         AS MachineId
FROM kiosks
WHERE ip_address = @ip_address;
