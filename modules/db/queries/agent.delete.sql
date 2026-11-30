-- Forget the cached agent report of one address (the kiosk moved away).
DELETE FROM kiosk_agent_reports WHERE ip_address = @ip_address;
