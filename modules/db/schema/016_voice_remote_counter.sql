-- ==================================================================
-- VR HEADSET MANAGER - remote talk change counter (migration 016)
--
-- The Talk pages read their queue of remote commands (Stream Deck keys,
-- GET /api/voice/remote-ptt) as soon as the server says it moved. They used
-- to react to the app_kv counter, which moves several times a second for
-- unrelated reasons (telemetry, page registry), so every open Talk page
-- read its queue two or three times a second. This counter moves only
-- when a remote command is queued (Send-VoiceRemotePtt, named query
-- voice_remote.touch); the SSE pump sends it like every db_versions row.
-- ==================================================================

INSERT OR IGNORE INTO db_versions(name) VALUES ('voice_remote');
