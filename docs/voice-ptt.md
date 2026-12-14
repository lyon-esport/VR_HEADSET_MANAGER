# Push to talk (voice)

[Back to documentation home](index.md)

The operator can talk to one headset, a group of headsets or every headset (push to talk), and can listen to what a player says in the headset microphone. The backend is `modules\voice_ptt.ps1`; the web routes (`modules\Pode_WebServer\routes\routes_voice.ps1`) and the console menu are thin frontends over the same functions.

## Architecture

```
Operator voice
  browser / PC microphone / test tone
        |  RTSP publish
        v
  MediaMTX path  ptt/op-<operator>
        ^
        |  RTSP play (the Companion app of each target headset)
  POST /voice/play  ... POST /voice/stop        (VRHM -> Companion, in parallel)

Player voice
  headset microphone -> scrcpy (audio only, Opus) -> pipe bridge -> ffmpeg -> MediaMTX path  mic/<headset path name>
```

* Operator path: `ptt/op-<operator>` - lower case, accents dropped, only `a-z 0-9 -`, 32 characters at most, `operator` when empty (`ConvertTo-VoiceOperatorPath`).
* Headset microphone path: `mic/<headset path name>` (same normalisation as the video path, `ConvertTo-RestreamPathName`).
* `ptt/*` and `mic/*` paths are never removed by `Sync-RestreamPaths` and are not listed as external streams.
* The talk start is sent to every target headset at the same time (`Invoke-CompanionPostMany`, one HTTP client, one short timeout), so 20 headsets with one asleep do not add up to a minute.
* Cross-process state (web server, VRMonitor, console) is the app_kv key `voice_state`: active operator sessions, active listens (headset, scrcpy pid, ffmpeg pid, recording file) and PC microphone pushes. Reading the state (`Get-VoiceState`) never writes. Stale entries are removed by `Invoke-VoiceStateMaintenance` (called by every start, by stops and by the console menu): listens whose scrcpy or ffmpeg process is gone or whose start claim is older than 60 s, dead PC microphone pushes, and operator sessions older than a 1 h safety net (their headsets are sent `/voice/stop` first). A stop never depends on the state (it also stops the headsets of the requested target, in addition to the recorded ones, and a start records every headset it tried, even one that did not answer in time): `Stop-VoicePtt` with no recorded session still sends the stop (to the given target, else to every headset). Pids are stored with the process start time and only killed when name and start time match. A listen is claimed in the state (`starting`, owner pid) before scrcpy is spawned, so two starts from different processes cannot both run. The state also holds a stop epoch raised by every emergency stop: a start that finds it changed when it records its work undoes that work.
* Groups are stored in the `voice_groups` and `voice_group_members` tables (migration `012_voice_groups.sql`). A headset can be in several groups. Deleting a group or removing a headset removes the membership rows (ON DELETE CASCADE). The change counter `voice_groups` moves on every change of either table.

## Configuration (`PTT` section of config.json)

| Key | Default | Meaning |
|---|---|---|
| `enabled` | true | Master switch. When false talk and listen requests are refused (HTTP 409). |
| `chime` | true | The headset plays a short tone when the operator starts talking. |
| `duck` | true | Ask the headset to lower the game audio while the operator speaks. |
| `duck_level` | 30 | Requested game volume in percent (0-100), sent as `duckLevel`. Only a request: the Companion app decides the real ducking depth. |
| `operator_voice_in_stream` | false | Sent as `allowCapture`: whether the operator voice may be captured with the headset audio (cast, recordings). |
| `record_player_answers` | false | While listening, also write the microphone to an `.mka` file in the headset recordings folder (`<recordFolder>\<date>\<name>\<name>_<stamp>_mic.mka`). |
| `latch_mode` | false | Talk page: the button stays on after one press. |
| `hotkey` | Space | Talk page: key held to talk. |
| `transport` | tcp | RTSP transport used by the headset (`tcp` or `udp`). |
| `jitter_ms` | 40 | Headset jitter buffer, clamped to 20-300. |
| `companion_timeout_ms` | 1500 | Per-headset timeout of the talk start/stop requests, clamped to 300-5000. |

Globals: `$global:PTT_<key>`. The settings are on the configuration page (accordion "Push to talk").

## Web routes

| Route | Lane | Purpose |
|---|---|---|
| `GET /api/voice/groups` | fast | Groups with members. |
| `POST /api/voice/groups` | fast | `{id?, name, color, sortOrder}`: create (no id) or update. |
| `POST /api/voice/groups/delete` | fast | `{id}` |
| `POST /api/voice/groups/members` | fast | `{groupId, headsetIds[]}`: replace the member set. |
| `POST /api/voice/groups/member` | fast | `{groupId, headsetId, action: 'add'\|'remove'}` (drag and drop). |
| `POST /api/voice/ptt/start` | priority | `{operator, target:{type:'headset'\|'group'\|'all', id}}` -> `{ok, path, error, results:[{headsetId,name,ok,error,ms}]}`. 409 when disabled. |
| `POST /api/voice/ptt/stop` | priority | `{operator, target?:{type,id}}` (idempotent; with no recorded session the stop is still sent to the target, else to all headsets). |
| `POST /api/voice/stop-all` | priority | Emergency stop: talk sessions, PC microphone pushes and listens. |
| `POST /api/voice/listen` | slow | `{headsetId, on}` -> `{ok, listening, micPath, recordFile, error}`. |
| `GET /api/voice/state` | fast | Active operators, listens, pushes. |
| `GET /api/voice/config[?operator=]` | fast | PTT settings, operator path, RTSP/WebRTC ports. |

Bad input answers 400, an unknown group 404, push to talk disabled 409.

## Console

Main screen, key `T` (Talk): list groups with members, create / rename / recolour / delete a group, set members (headset ids), listen to a headset on/off, send a test tone (1 kHz, Opus, to `ptt/op-console`), talk from this PC microphone (DirectShow device chosen from `ffmpeg -list_devices`, any key to stop), show the state, stop everything.

## Companion API contract (headset side)

All requests carry the fleet token in the `X-VRHM-Token` header like the other Companion POST routes. Default Companion port.

* `POST /voice/play` body `{ path, rtspPort, transport, chime, duck, duckLevel, allowCapture, jitterMs }`. The headset opens an RTSP player on `rtsp://<this server>:<rtspPort>/<path>` over `transport`, with a jitter buffer of `jitterMs`. Answer `{ ok: true }` or `{ ok: false, error }`.
* `POST /voice/stop` body `{ path }` stops that path; no path or `path: "*"` stops whatever is playing (used by the emergency stop). Answer `{ ok: true }`.
* `GET /voice/status` -> `{ ok, playing, path, since }`.

The request does not carry the server address: the Companion uses the address of the server it reports to.

## Limits

* The talk start needs the Companion app with the voice feature on the headset; an older Companion answers an error and is reported as failed in `results`.
* Listening needs MediaMTX enabled and a streaming capture mode (not `LocalWindow`). The first audio arrives about 5 seconds after the start. scrcpy is started with `--no-video --no-control --no-playback --audio-source=mic --audio-codec=opus`; `--no-window` must not be added (it crashes scrcpy 5.0.1 with `--no-video`). No `adb reverse` tunnel is used.
* The Companion is expected to end a talk session by itself after 10 minutes (`maxTalkSec`).
* The test tone and the PC microphone push publish through ffmpeg on the VRHM PC (needs `ffmpeg.exe` and a running MediaMTX); the browser microphone is published by the Talk page itself.