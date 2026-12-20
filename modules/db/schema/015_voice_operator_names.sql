-- ==================================================================
-- VR HEADSET MANAGER - random operator names (migration 015)
--
-- The dice of the Talk page (and a device without a name) draws an operator
-- name from this list (Register-VoiceOperatorName in modules\voice_ptt.ps1).
-- It was a fixed list in the code; it is now edited on the configuration
-- page (GET/POST /api/voice/operator-names) and in the console.
--
-- Design points:
--   * name is the primary key, case-insensitive: no duplicate in any case.
--   * Seeded once here with the built-in list ($script:VoiceOperatorNames,
--     which stays the default: "Restore default names" and an empty table
--     both use it). Removing a name does not rename a device using it.
--   * Display order = insertion order (rowid).
--
-- ASCII only.
-- ==================================================================

CREATE TABLE IF NOT EXISTS voice_operator_names (
    name       TEXT NOT NULL PRIMARY KEY COLLATE NOCASE,
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ','now'))
);

INSERT OR IGNORE INTO voice_operator_names (name) VALUES
    ('God'),
    ('Zeus'),
    ('Odin'),
    ('Thor'),
    ('Athena'),
    ('Apollo'),
    ('Hermes'),
    ('Poseidon'),
    ('Anubis'),
    ('Merlin'),
    ('Gandalf'),
    ('The Master'),
    ('The Architect'),
    ('The Oracle'),
    ('The Narrator'),
    ('The Wizard'),
    ('The Boss'),
    ('The Chosen One'),
    ('The Puppet Master'),
    ('The Voice'),
    ('Big Boss'),
    ('Game Master'),
    ('Dungeon Master'),
    ('Grand Master'),
    ('Supreme Leader'),
    ('Overlord'),
    ('Captain'),
    ('Commander'),
    ('Admiral'),
    ('Mission Control'),
    ('Ground Control'),
    ('Control Tower'),
    ('Voice From Above'),
    ('Guardian Angel'),
    ('Deus Ex Machina'),
    ('Final Boss'),
    ('Morpheus'),
    ('Trinity'),
    ('Neo'),
    ('Niobe'),
    ('Tank'),
    ('Link'),
    ('Switch'),
    ('Apoc'),
    ('Dozer'),
    ('Mouse'),
    ('Agent Smith'),
    ('The Keymaker'),
    ('The Merovingian'),
    ('Persephone'),
    ('Seraph'),
    ('The Trainman'),
    ('Zion'),
    ('Thanos');
