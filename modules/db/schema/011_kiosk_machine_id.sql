-- ==================================================================
-- VR HEADSET MANAGER - kiosk identity by machine id (migration 011)
--
-- A kiosk used to be identified by its IP address only, so a DHCP change
-- created a second row for the same PC. The advanced agent reports a stable
-- machine id (SMBIOS UUID, else MachineGuid, else hostname on Windows;
-- /etc/machine-id on Linux) that survives agent updates and reinstalls.
-- kiosks.machine_id is that id ('' = not known yet: basic kiosk, or no
-- report since this migration). One row per PC is enforced by a partial
-- unique index. The auto-add denylist also remembers the machine id, so a
-- removed kiosk stays removed when it comes back at another address.
--
-- Kiosk history need not be kept (operator decision): the transient agent
-- report cache and the command queue are emptied, the agents refill the
-- cache within seconds. Kiosk rows themselves are kept.
--
-- ASCII only.
-- ==================================================================

ALTER TABLE kiosks ADD COLUMN machine_id TEXT NOT NULL DEFAULT '';
CREATE UNIQUE INDEX IF NOT EXISTS ux_kiosks_machine_id ON kiosks(machine_id) WHERE machine_id <> '';

ALTER TABLE kiosk_autoadd_ignore ADD COLUMN machine_id TEXT NOT NULL DEFAULT '';
CREATE INDEX IF NOT EXISTS ix_kiosk_ignore_machine_id ON kiosk_autoadd_ignore(machine_id);

DELETE FROM kiosk_agent_reports;
DELETE FROM kiosk_commands;
