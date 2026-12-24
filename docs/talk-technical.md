# Talk - technical overview

[Back to documentation home](index.md) · User guide: [Talk](talk.md)

![Talk architecture](pics/talk_architecture.svg)

Operators talk to headsets from a browser and hear the players' microphones. Backend: `modules\voice_ptt.ps1` (talks, listens, groups, state) and `modules\voice_conference.ps1` (conferences, announcements). The web routes (`modules\Pode_WebServer\routes\routes_voice.ps1`) and the console Voice menu (main key `T`) are thin frontends over the same functions. Decisions: ADR-0051 (push to talk), ADR-0052 (HTTPS), ADR-0053 (conference), ADR-0055 (one group per headset), ADR-0056, ADR-0057, ADR-0059 (ready player microphones).

## Voice paths

| Path | From -> to | How |
|---|---|---|
| Operator voice | browser -> headsets | WHIP publish to MediaMTX `ptt/op-<operator>`; the VRHM Companion app of each target plays it over RTSP (`POST /voice/play`, `/voice/stop` on port 8765, sent to all targets in parallel). An announcement is `exclusive`: the headset silences its other voices. |
| Player voice | headset -> browser | Companion app microphone (G.722 or Opus, 20 ms packets) -> MediaMTX `mic/<headset>` -> WHEP in the page. scrcpy audio is the fallback (`PTT.headset_mic_source`). |
| Conference | headsets <-> headsets | Mixer process `modules\voice\voice_mixer_host.ps1` + `voice_mixer.cs`: plays the loudest voices (`conference_max_speakers`) back to the players of the group. |
| HTTPS | phone / tablet -> server | Allowlisted TLS front `VrhmTalkTlsProxy` on `PTT.https_port` (8443) inside the web server process, local CA in `data\https`. A request on a kept upstream connection that died is retried once, GET / HEAD only. The whole web UI works on this port; `X-Forwarded-Host` carries the address the browser used, for the same-site checks (`Get-RequestSiteHost`). |
| Stream Deck | key -> Talk page | `/api/voice/remote-ptt` lease queue, read by the Talk page of that operator; the voice is that page's microphone. |

## State

- Cross-process state: app_kv `voice_state` (operators, listens, warm links, ready microphones), read with `Get-VoiceState`, cleaned by `Invoke-VoiceStateMaintenance`. Conferences: app_kv `voice_conferences` / `voice_conference_live`. Stream Deck queue: app_kv `voice_remote_ptt`.
- Groups: tables `voice_groups` and `voice_group_members` (migrations 012 and 014: a headset is in one group at most).
- **Announcement hush:** an announcement and its start/end sounds mark the operator entry `hush`. `Get-VoiceHushedHeadsetIds` lists those headsets, `/api/voice/state` returns them as `hushedIds`, and every page sets those players' gain to 0 (`VoiceClient.setHush`). `Test-VoiceAnnouncement` pauses the conference mixers of those rows and ignores entries past their end.

## Safety nets

- **Periodic clean-up:** the VRMonitor slow tick runs `Invoke-VoiceStateMaintenanceTick` every 30 s: ready links nobody renews, dead listens and ended sounds are closed, and `Stop-VoiceUnheardListens` stops a listen whose `mic/<headset>` path had no reader on two checks (not recorded, not in a conference).
- **STOP ALL** raises the stop epoch; a talk, a listen or a ready link set up meanwhile is undone (`Set-VoiceReady` is fenced too). Headsets that are not connected do not make it report a failure.
- **Talk on / off** (`PTT.enabled`) is followed by every process within a second (`Sync-FeatureSwitches` watches config.json, as for the other [feature switches](configuration.md#feature-switches)).
- **Cross-site guard:** a POST to `/api/voice/*` whose `Origin` is another host, or marked `Sec-Fetch-Site: cross-site`, is refused with 403 (`Test-VoiceRequestAllowed`). No header is required, so the Stream Deck plugin and scripts are unaffected.

## Web API (`/api/voice/...`)

| Route | Purpose |
|---|---|
| `ptt/start`, `ptt/stop`, `stop-all` | Start / stop a talk (`target: {type: headset\|group\|all, id, announce?}`); emergency stop of everything. Priority lane. |
| `remote-ptt` | Stream Deck: POST queues a command, GET is the Talk page's lease poll. |
| `listen`, `listen-target`, `ready` | Hear a headset microphone; keep links ready so a press is heard at once. |
| `conference`, `sound`, `sounds`, `sound-file` | Conference on/off; announcement sounds; uploaded sounds. |
| `state`, `delivery` | Who talks to whom, listens, conferences, `hushedIds`; does each headset hear the talker. |
| `groups`, `groups/member(s)`, `groups/delete`, `levels`, `reduce`, `enabled` | Teams, levels, near-headset reduction, PTT on/off per headset. |
| `config`, `operator`, `operator/scope`, `operator-names`, `my-operator`, `ca.crt` | Page settings, operator names and scopes, Stream Deck operator lookup, CA certificate. |

Errors: 400 bad input, 403 not allowed, 404 unknown group, 409 Talk disabled.

## Settings (`PTT` section of config.json)

| Key | Default | Meaning |
|---|---|---|
| `enabled` | true | Talk on / off for the whole application. |
| `headset_speaker_pct` / `headset_mic_pct` | 50 / 100 | Default Speaker (minimum voice volume in the headset) and Mic (how loud operators hear players). |
| `duck`, `duck_level` | true, 30 | Lower the game audio while an operator talks. |
| `latch_mode`, `hotkey` | false, Space | Default call mode of a new browser; hold-to-talk key. |
| `announce_sound`, `announce_end_sound`, `announce_wait_chime` | station, roger, false | Announcement sounds; wait for the start sound before opening the microphone. |
| `conference_start_sound`, `conference_stop_sound`, `conference_max_speakers` | rise, fall, 4 | Conference sounds and voices mixed at once. |
| `headset_mic_source`, `listen_codec`, `listen_agc` | auto, g722, true | Who sends the player microphone, its codec, PC levelling of quiet microphones. |
| `ready_player_mics`, `answer_tail_sec` | true, 0 | Keep player microphones ready (unheard); seconds players stay heard after a walkie release. |
| `https_enabled`, `https_port` | true, 8443 | HTTPS copy of the whole site, independent of `PTT.enabled` (a port change needs a restart). |

Every key has a default in `modules\config_files_loader.ps1` (`$global:PTT_<key>`, read through `Get-VoiceSetting`) and is edited on the configuration page, section Talk.

## Tests

- `scripts\Test-VoicePtt.ps1`: backend, state, groups, hush, page source checks.
- `scripts\Test-TalkHttps.ps1`: TLS front.
- `scripts\Test-VoiceGuard.js` (Node): audio loop guard.

Doc screenshots use the test operator name *Niobe* and offline video tiles only.
