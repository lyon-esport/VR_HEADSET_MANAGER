-- A remote talk command was queued: moves the voice_remote change counter (Talk pages read their queue).
UPDATE db_versions SET version = version + 1 WHERE name = 'voice_remote';
