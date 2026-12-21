-- Marks a timer start / pause / resume / stop: moves the headset_timers change counter (the SSE
-- pump tells the pages, which then read the timer status once instead of every second).
UPDATE db_versions SET version = version + 1 WHERE name = 'headset_timers';
