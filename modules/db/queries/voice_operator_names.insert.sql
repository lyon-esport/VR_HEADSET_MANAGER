-- Add one random operator name (no-op when it exists in any case).
INSERT OR IGNORE INTO voice_operator_names (name) VALUES (@name);
