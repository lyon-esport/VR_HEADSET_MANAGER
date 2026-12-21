# Talk - technical reference

[Back to documentation home](index.md) · User guide: [Talk](talk.md)

![Talk architecture](pics/talk_architecture.svg)

The operator talks to one headset, a group of headsets or every headset, and hears what the players say in the headset microphone. The backend is `modules\voice_ptt.ps1` (talks, listens, groups, state) and `modules\voice_conference.ps1` (conferences, announcements); the web routes (`modules\Pode_WebServer\routes\routes_voice.ps1`) and the console Voice menu (main key T) are thin frontends over the same functions. Decisions: ADR-0051 (push to talk), ADR-0052 (HTTPS), ADR-0053 (conference), ADR-0055 (one group per headset), ADR-0056, ADR-0057, ADR-0059 (ready player microphones).

## Paths in short

| Path | From -> to | How |
|---|---|---|
| Operator voice | browser -> headsets | WHIP publish to MediaMTX `ptt/op-<operator>`, the Companion app of each target plays it over RTSP (`POST /voice/play`, `exclusive` for an announcement) |
| Player voice | headset -> browser | Companion app microphone (G.722 or Opus, 20 ms packets) -> MediaMTX `mic/<headset>` -> WHEP in the page; scrcpy audio is the fallback |
| Conference | headsets <-> headsets | mixer process (`modules\voice\voice_mixer_host.ps1` + `voice_mixer.cs`) plays the loudest voices back to the players of the group |
| HTTPS | phone / tablet -> server | allowlisted TLS front `VrhmTalkTlsProxy` on `PTT.https_port` (8443) in the web server process; a request on a kept upstream connection that the web server closed is retried once, only for GET / HEAD (never a POST) |
| Stream Deck | key -> Talk page | `/api/voice/remote-ptt` lease queue read by the Talk page of the operator (the voice is that page's microphone) |

## Tests

`scripts\Test-VoicePtt.ps1` (backend, state, groups, hush, page source checks), `scripts\Test-TalkHttps.ps1` (TLS front), `scripts\Test-VoiceGuard.js` (loop guard, Node). Doc screenshots use the test operator name *Niobe* and offline tiles only.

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
  headset microphone -> VRHM Companion app (echo removed, Opus 20 ms, RTSP) -> MediaMTX path  mic/<headset path name>
  or, as a fallback: headset microphone -> scrcpy (audio only, raw PCM in WAV) -> pipe bridge -> ffmpeg (low-delay Opus) -> MediaMTX path  mic/<headset path name>
```

* Operator path: `ptt/op-<operator>` - lower case, accents dropped, only `a-z 0-9 -`, 32 characters at most, `operator` when empty (`ConvertTo-VoiceOperatorPath`).
* Headset microphone path: `mic/<headset path name>` (same normalisation as the video path, `ConvertTo-RestreamPathName`).
* `ptt/*` and `mic/*` paths are never removed by `Sync-RestreamPaths` and are not listed as external streams.
* The talk start is sent to every target headset at the same time (`Invoke-CompanionPostMany`, one HTTP client, one short timeout), so 20 headsets with one asleep do not add up to a minute.
* Cross-process state (web server, VRMonitor, console) is the app_kv key `voice_state`: active operator sessions, active listens (headset, scrcpy pid, ffmpeg pid, recording file) and PC microphone pushes. Reading the state (`Get-VoiceState`) never writes. Stale entries are removed by `Invoke-VoiceStateMaintenance` (called by every start, by stops and by the console menu): listens whose scrcpy or ffmpeg process is gone or whose start claim is older than 60 s, dead PC microphone pushes, and operator sessions older than a 660 s safety net (the Companion ends a talk by itself after 600 s; their headsets are sent `/voice/stop` first). A stop never depends on the state (it also stops the headsets of the requested target, in addition to the recorded ones, and a start records every headset it tried, even one that did not answer in time; at the stop a headset that answers an HTTP error stays recorded for a retry, while one that does not answer at all, offline or asleep, or has no voice feature (404) is dropped, so a talk to offline headsets never lingers): `Stop-VoicePtt` with no recorded session still sends the stop (to the given target, else to every headset). Pids are stored with the process start time and only killed when name and start time match. A listen is claimed in the state (`starting`, owner pid) before scrcpy is spawned, so two starts from different processes cannot both run. The state also holds a stop epoch raised by every emergency stop: a start that finds it changed when it records its work undoes that work.
* Groups are stored in the `voice_groups` and `voice_group_members` tables (migration `012_voice_groups.sql`). A headset is in one group at most (migration `014_voice_group_one_per_headset.sql`, unique index, ADR-0055): putting it in another group moves it. On the update, a headset that was in several groups keeps the most recently added one; the others are logged once as a WARNING. Deleting a group or removing a headset removes the membership rows (ON DELETE CASCADE). The change counter `voice_groups` moves on every change of either table.

## Configuration (`PTT` section of config.json)

| Key | Default | Meaning |
|---|---|---|
| `enabled` | true | Master switch. When false talk and listen requests are refused (HTTP 409). |
| `chime` | true | The headset plays a short tone when the operator starts talking. |
| `duck` | true | Ask the headset to lower the game audio while the operator speaks. |
| `headset_mic_pct` | 100 | How loud the operators hear the players, 0 to 200 % (100 = as received). Applied by the pages (Talk page Listen, the talk button answer). Global value of the **Headset mic** slider of the Talk page. |
| `headset_speaker_pct` | 50 | Global value of the **Headset speaker** slider of the Talk page (was `min_voice_volume_pct`, renamed by the configuration update with its value kept). The operator voice is never quieter than this percentage of the headset volume range, even when the player turned the sound down (0 = it follows the player volume). Sent as `minVolumePct`. The voice itself is amplified first (up to 6 dB, peaks rounded off): the game does not change. When the player volume is too low for that (under about 40 % for a minimum of 50), the headset volume is raised by the missing part during the talk, game included, then put back; a volume the player changes meanwhile is kept. Companion 1.7.1+. |
| `duck_level` | 30 | Requested game volume in percent (0-100), sent as `duckLevel`. Only a request: the Companion app decides the real ducking depth. |
| `operator_voice_in_stream` | false | Sent as `allowCapture`: whether the operator voice may be captured with the headset audio (cast, recordings). |
| `record_player_answers` | false | While listening, also write the microphone to an `.mka` file in the headset recordings folder (`<recordFolder>\<date>\<name>\<name>_<stamp>_mic.mka`). |
| `near_voice_reduction` | true | A headset close to the operator plays their voice more quietly, so it does not loop back (see Audio loop protection). |
| `listen_agc` | true | The PC turns a quiet headset microphone up (up to +20 dB, towards -20 dBFS) for Listen, conferences and the Talk button answers. Paused while a loop is seen. |
| `announce_sound` | `builtin:station` | Sound the headsets (and the announcer's page) play before an Announce: `none`, `chime` (the two tones of the headset app), `builtin:<id>` or `custom:<id>` (see *Sounds*). Read at each Announce. |
| `announce_wait_chime` | false | Announce: off = the microphone opens as soon as the announcement sound is under way, so the voice is heard at once together with the sound (the sound is an exclusive voice too, not silenced by the announcement). On = the microphone opens only once the sound ended (*Chime...* meanwhile). |
| `announce_end_sound` | `builtin:roger` | Sound played the same way when an Announce ends: `none`, `builtin:<id>` or `custom:<id>`. |
| `conference_start_sound` | `builtin:rise` | Sound the players (and the Talk pages that joined) hear when a conference starts: `none`, `builtin:<id>` or `custom:<id>`. |
| `conference_stop_sound` | `builtin:fall` | Same, just before a conference stops. |
| `answer_tail_sec` | 0 | Walkie-talkie (Talk page and capture pages): the players stay heard this long after the release, once they went quiet (0 to 60). 0 = they are heard only while *Hold to talk* is held. Sent to the pages as `answerTailSec`. CLI: Voice menu, option T. |
| `ready_player_mics` | true | While a voice link is kept ready on a headset (instant press), its headset app (1.8 or newer) also keeps sending its microphone to the PC, unheard, so a press hears the player at once (ADR-0059). About 50 kbit/s per headset. Off while `record_player_answers` is on or `headset_mic_source` is `scrcpy`; never starts scrcpy. Console: Voice menu, R. |
| `headset_mic_source` | `auto` | Who sends the headset microphone: `auto` (Companion app, scrcpy when it cannot), `companion` or `scrcpy`. |
| `latch_mode` | false | Call mode of a browser where nobody chose one yet: false = walkie-talkie, true = phone call. |
| `hotkey` | Space | Talk page key: walkie-talkie = held to talk, phone call = press to mute / unmute. A `KeyboardEvent.code` (`Space`, `F9`, `KeyT`, `Numpad0`...); a value typed by hand (`t`, `F9`) still works. Set on the config page with *Set key* + a key press (`website/assets/hotkey.js`): Tab, Escape, F5, F11, F12 and keys held with Ctrl / Alt / Windows are refused (the Talk page ignores those). |
| `transport` | tcp | RTSP transport used by the headset (`tcp` or `udp`). |
| `conference_max_speakers` | 4 | How many voices a conference plays at the same time (1-8): the loudest ones. |
| `jitter_ms` | 40 | Headset jitter buffer, clamped to 20-300. |
| `companion_timeout_ms` | 1500 | Per-headset timeout of the talk start/stop requests, clamped to 300-5000. |
| `https_enabled` | true | Also serve the Talk page over HTTPS, in parallel of the HTTP site (see *HTTPS for tablets and phones*). Followed within about 10 s, no restart. |
| `https_port` | 8443 | Port of the HTTPS Talk page, 1024-65535. A change needs an application restart: the Windows firewall rule is updated at start (one administrator prompt). |

Globals: `$global:PTT_<key>`. The settings are on the configuration page (accordion "Push to talk").

## Web routes

| Route | Lane | Purpose |
|---|---|---|
| `GET /api/voice/groups` | fast | Groups with members. |
| `POST /api/voice/groups` | fast | `{id?, name, color, sortOrder}`: create (no id) or update. |
| `POST /api/voice/groups/delete` | fast | `{id}` |
| `POST /api/voice/groups/members` | fast | `{groupId, headsetIds[]}` -> `{ok, count, moved:[{headsetId, fromGroupId}], error}`: replace the member set; a listed headset in another group is moved. |
| `POST /api/voice/groups/member` | fast | `{groupId, headsetId, action: 'add'\|'remove'}` -> `{ok, movedFrom, error}` (drag and drop). `add` moves the headset out of its old group (`movedFrom` = that group id, 0 = none). |
| `POST /api/voice/ptt/start` | priority | `{operator, target:{type:'headset'\|'group'\|'all', id, announce?}}` -> `{ok, path, error, results:[{headsetId,name,ok,error,ms}]}`. 409 when disabled. |
| `POST /api/voice/ready` | slow | `{operator, voiceId, headsetIds:[ids], on}` -> `{ok, path, ready:[ids], error}`: keeps the voice path of this page ready (silent) on those headsets so a press is heard at once (`Set-VoiceReady`, ADR-0056). Renewed every 60 s; a link not renewed for 150 s is closed. `on:false` or an empty list releases them (no permission needed, sent as a beacon when the page closes). 409 when push to talk is disabled. |
| `POST /api/voice/ptt/stop` | priority | `{operator, target?:{type,id}}` (idempotent; with no recorded session the stop is still sent to the target, else to all headsets). |
| `POST /api/voice/remote-ptt` | priority | `{operator, action, holdId, target:{type,id,announce?}}` -> `{ok, seq, path, error}`. Remote control of the Talk page open under that operator name (Stream Deck), see *Remote control API*. `action`: `down` / `hold` / `up` (held talk), or the one-shot `join`, `leave`, `mute`, `unmute`, `phone`, `walkie`. `target` required for `down` and `join`; holdId 8-64 letters, digits, dashes (any unique id for a one-shot). 409 when disabled (`down`, `join`). |
| `GET /api/voice/remote-ptt?operator=&after=&pageId=&state=` | priority | -> `{ok, seq, path, pages:[id], commands:[{seq, action, holdId, target:{type,id}, ageMs}], state}`: the queued remote commands of that operator, the live Talk pages, and `state` = what the owner page does (`{joined:{type,id}\|null, muted, mode:'phone'\|'walkie', talking, at}`, null when no page reported in 30 s). The owner page sends its own `state` (JSON) with this poll; a remote reads it with only `operator`. 500 when the queue cannot be read. |
| `GET /api/voice/operator-names` | fast | -> `{ok, names, isDefault, defaults, maxLength}`: the random operator names (see *Operator name*). `POST` `{name}` adds one, `POST .../delete {name}` removes one, `POST .../reset {}` puts the built-in list back. |
| `GET /api/voice/my-operator` | fast | -> `{ok, operator, device, connected, at}`: the operator name of the Talk page last seen from the calling computer (see *Remote control API*); `operator` '' when none. |
| `POST /api/voice/stop-all` | priority | Emergency stop: talk sessions, PC microphone pushes and listens. |
| `POST /api/voice/listen` | slow | `{headsetId, on}` -> `{ok, listening, micPath, recordFile, error}`. With `on: false, ifUnused: true` the listen goes on when another page still plays it. |
| `POST /api/voice/enabled` | slow | `{headsetId, enabled}`: push to talk on / off for one headset. Answers `{ok, enabled, applied, error}`; `applied` = the headset took it now, otherwise it is sent when the headset reports. |
| `POST /api/voice/conference` | slow | `{type:'group'\|'all', id, on, operator}` -> `{ok, error}`: switches a conference (see *Conference*). 403 for a section the operator is not placed in. |
| `GET /api/voice/sounds` | slow | `{ok, builtin:[{id,label}], custom:[{id,name,durationSec}], choices:{announce, announce_end, conference_start, conference_stop}, maxBytes, maxSec}`. |
| `POST /api/voice/sounds` | fast | `{name, data: base64}` -> `{ok, id, error}`: adds a sound (`Add-VoiceSound`). Permission `conference.switch`. Body at most 4.3 MB. |
| `POST /api/voice/sounds/delete` | fast | `{id: 'custom:<id>'}` -> `{ok, error}`. A choice that used it goes back to its default. |
| `GET /api/voice/sound-file?id=` | slow | The WAV of a sound (config page preview, Talk page). 404 when unknown. |
| `POST /api/voice/sound` | slow | `{kind:'announce'\|'announce_end', operator, target?:{type:'group', id}}` -> `{ok, played, durationSec, leadMs, error}`: plays the announcement sound in the operator's place (everybody, or their group), or in the team given by `target` (the joined team of the Talk page, limited by the operator scope). The Talk page opens the microphone after `leadMs + durationSec`; `announce_end` is sent when the announcement ends. |
| `GET /api/voice/state` | fast | Active operators (`announce` = an announcement), listens, pushes, and `conferences:[{key, type, id, by, path, running, paused, waiting, headsets:[{id, name, state, speaking}]}]`. |
| `GET /api/voice/delivery?operator=` | slow | While that operator talks: does each target headset hear it? -> `{ok, active, path, headsets:[{headsetId, name, status, state, packets, lost, underruns, levelDb, lastPacketAgoMs, error}], summary:{heard, silent, waiting, failed, total}}`. `status` is `heard` (playing, fresh packets, output level above -45 dBFS), `silent` (playing but near silence), `waiting` (not playing yet / no recent packet), `error`, `idle` (no session for the path), `novoice` (Companion without the voice feature, HTTP 404) or `unreachable`. One parallel `GET /voice/status` per headset, at most 800 ms; a headset that did not answer is not asked again for 5 s (`Get-VoiceDelivery`). |
| `GET /api/voice/config[?operator=]` | fast | PTT settings, operator path, RTSP/WebRTC ports, `whipBaseUrl` / `whepBaseUrl` (`http://<host>:<webrtc port>`, or `https://<host>:<https port>/webrtc` for a page opened over HTTPS), `https` (`{enabled, running, port, lastError, caFingerprint}`), `mediamtxEnabled`, `texts` (translated Talk page texts). |
| `GET /api/voice/ca.crt[?inline=1]` | fast | The public certificate of the local authority, for a device to trust. `inline=1` (iOS) leaves the attachment header out. 404 when there is none. |

Bad input answers 400, an unknown group 404, push to talk disabled 409.

## Talk page

`/vrhm_talk.html` (top bar button **Talk**, left of Monitoring; files `website\vrhm_talk.html` and `website\assets\vrhm_talk.js`, vanilla JavaScript, no library). Made for a phone or a tablet first, with a computer layout from 1000 px wide; dark and light theme like the other pages.

| Phone (dark) | Phone (light, phone call mode) | Teams (light) | My settings |
|---|---|---|---|
| ![Talk page on a phone](pics/talk_phone_call.jpg) | ![Talk page in light mode](pics/talk_phone_light.jpg) | ![Teams view](pics/talk_phone_groups_light.jpg) | ![My settings](pics/talk_phone_settings.jpg) |

![Talk page on a computer](pics/talk_desktop_call.jpg)

![Teams on a computer](pics/talk_desktop_groups.jpg)

**Header**: the title, the **On air** switch, the walkie-talkie / phone call switch (`assets\call_mode.js`) and the gear that opens **My settings**. **On air** concerns only the operator of this page: turning it off leaves the call, ends a talk or announcement of this page and stops its listens; conferences and the other operators go on. The page stays off air (no Join, no talk, no instant links) until the switch is turned on again. Talk for the whole application is switched on and off in the configuration (`PTT.enabled`, console Voice menu `E`, `Set-VoiceEnabled`): turning it off ends every communication on the server (`Stop-VoiceAll`) and the open Talk pages let go. *Emergency stop all* in **My settings** (with confirmation) stops every call, conference, announcement and listen for every operator (`/api/voice/stop-all`).

**Call view** (tab *Call*):

* **Team selector** at the top, filled with the colour of the team (*All headsets* for everybody), with the number of connected headsets inside it. On a computer it is a list on the left. An operator limited to one group only has that group.
* **Conference row**: one *Conference* on/off switch (on = the conference of the team runs), and while joined the bold *In call 0:59* on its left. No status text: who speaks shows on the headset rows (green frame and voice bar).
* **Operators** of the team (purple chips; yours says *(you)*).
* **Headsets**: the connected headsets of the team only, one chip each with its online dot, its live voice bar and one round button: walkie-talkie = blue microphone, hold to talk to that headset alone; phone call, not joined = green phone, call that headset alone (red to hang up); joined = mute that headset for me (local to this page; not available while it is in a conference). Headsets of the call get a green frame and an *in call* / *muted* tag.
* **Right rail**: *Join* / *Leave* of the team (hint *Join to talk and announce*), **Announce** once joined (to the joined team, with the number of connected headsets), then at the bottom, once joined, *Mute me* (phone call) or *Hold to talk* (walkie-talkie) and the talk key. Before joining the rail shows only *Join*. The page carries no explanation text.
* An announcement by another operator covers the page ("X is announcing", to whom and for how long) until it ends.

**Groups view** (tab *Groups*): *+ Team*, the *All headsets* box (operators not limited to a group), the *Unassigned* pool and one block per team in the team colour (text black or white, whichever reads best). The block menu (three dots) has *Rename*, *Change colour* and *Delete team*. Each block has the operators of the team, the **Team levels** (Speaker and Mic, see below) and the headset rows: grip, online dot, name, **Own levels** switch (shows Speaker and Mic for that headset; off = it follows its team again) and the row menu (team, Talk on this headset). Offline headsets are greyed. Headsets and operators are dragged with the mouse, a finger or a pen (Pointer Events) to another team, or to *Unassigned*; every change is saved at once through `/api/voice/groups*` and other operators see it within 10 s. On a computer the boxes are columns.

**My settings** (gear): operator name and dice (a new random name), microphone device, *Hold to test* and level meter, **My levels** (global Speaker = my voice in the headsets, Mic = how loud I hear the players), **Sound processing** of this browser (*Echo remover* = browser echo cancellation, `localStorage` `vrhm-talk-echo`; *Auto gain (players)* = the levelling of quiet headset microphones, `vrhm-talk-agc`, overrides `PTT.listen_agc` for this browser; *Mute Listen while an operator talks*), the **hold-to-talk key** of this browser (*Set key*, `vrhm-talk-hotkey`, else `PTT.hotkey`), a link to the server talk settings (configuration page) and **Emergency stop all** (same confirmation).

**Top bar**: the *Talk* button is shown only when `PTT.enabled` is on and opens the HTTPS Talk page (through `talk_trust.html`). While a Talk page of this browser is in a call, the button takes the colour of that team on every page (`TopBar.setTalkColor`, BroadcastChannel `vrhm-call`).

**Video Monitor dock**: when Talk is enabled the Video Monitor has a slim tab on the right; `|<` opens the Talk page (`vrhm_talk.html?dock=1`, loaded the first time it is opened) in a 390 px panel and the video tiles shrink; `>|` hides it. Hidden, the tab shows the team and the time of the call with a live dot. The tiles of the headsets in the call get a green frame and an *in call* / *muted* tag. File `website\assets\talk_dock.js`; open or hidden is kept per browser (`vrhm-talk-dock`). On a plain HTTP page the panel loads the HTTPS Talk page (the microphone needs a secure page).

Under the hood (unchanged):

* **Voice publishing**: the microphone is opened on the first talk (echo cancellation as set in My settings, noise suppression, no automatic gain) and published with WHIP to `ptt/op-<name>`. The connection stays open and the audio track is only enabled while talking, so a press has no connection delay. The WHIP/WHEP session resource (`Location` header) is deleted when the connection is closed or the page is left. A signalling request is abandoned after 6 s. A lost connection is re-opened with a growing delay (1, 2, 4, 8, 15 s). `POST /api/voice/ptt/start` is sent on the press and `/ptt/stop` on the release, in order (a quick tap never sends the stop before the start); after a failed or timed-out start the stop is sent again 2 s later. A phone call survives a focus change and a hidden tab, every other talk ends there; a closed page ends everything.
* **Heard feedback**: while talking the page polls `GET /api/voice/delivery` every 500 ms and a summary `N/M headsets hear you` appears in My settings.
* **Status**: `GET /api/voice/state` every second shows who talks to which target (several operators can talk at once) and which headsets are listened to; chips and buttons addressed by another operator get a red frame.
* **Listen** (started by Join): `POST /api/voice/listen` then `mic/<headset>` played with WHEP. The chip shows a small button only when the browser blocked the sound (tap to hear) or the voice is turned down because the headset is near this PC.
* Texts: English defaults are in `vrhm_talk.js`; the `Voice.Talk` translation group is sent by `GET /api/voice/config` (`texts`) and overrides them.

### WebRTC, MediaMTX and HTTPS

* The generated `mediamtx.yml` already enables WebRTC (`webrtc: true`, `webrtcAddress` and the UDP mux on `mediamtx.webrtc_port`), which serves both WHIP (publish) and WHEP (play). Nothing was added to the generator: MediaMTX answers CORS with `*` by default, so the page (served by the VRHM web server) can call the WebRTC port of the same PC directly, and `ptt/*` / `mic/*` are accepted by the `all_others` path (streaming capture modes; `LocalWindow` has no such path and push to talk is refused there anyway).
* The page reads the base URL from `GET /api/voice/config` (`whipBaseUrl` / `whepBaseUrl`) and never hardcodes a port. Over HTTP it is the WebRTC port of MediaMTX on the host the browser used. Over HTTPS it is `/webrtc` on the HTTPS port: only the WHIP/WHEP calls go through it, the audio itself goes directly between the device and MediaMTX (encrypted by WebRTC in both cases). `webrtcEncryption` of MediaMTX stays **off**: the video pages use the same listener over HTTP. The WebRTC port (TCP and UDP) must be reachable from the tablet: the application's firewall step opens it with the other MediaMTX ports.
* **The microphone needs a secure context.** Browsers only expose `navigator.mediaDevices` on HTTPS pages and on `localhost`. On the VRHM PC, `http://localhost:<web port>/vrhm_talk.html` works with nothing to do. Every other device goes through HTTPS, below.
* Browsers hide the local network addresses in WebRTC candidates until the microphone is granted; the page asks for it before connecting, so the LAN address is offered to MediaMTX.

### HTTPS for tablets and phones

The HTTP site is unchanged. The web server process also listens on `PTT.https_port` (module `https_talk.ps1`, ADR-0052) and serves **the whole web UI** there (ADR-0057): every page and route, `/` included, and the WHEP signalling of every MediaMTX stream under `/webrtc/<path>/whep` so the video plays on HTTPS pages. Links are relative, so once on HTTPS a device stays on HTTPS. A capture page opened over plain HTTP from another device reopens itself on the HTTPS port when voice is turned on there. Uploads above 1 MiB are streamed through. The VRHM PC itself (localhost) stays on HTTP.

**What happens on a device**

1. Open the Talk page as usual: the **Talk** button of the top bar (left of Monitoring; shown only while push to talk is enabled, and it always goes through `/talk_trust.html`, so it lands on the HTTPS page, on the VRHM PC too), menu Config > Talk, or `http://<PC>:<web port>/vrhm_talk.html`. From any device other than the VRHM PC, the server answers with a redirect to `/talk_trust.html`. No other page is ever redirected.
2. That page tries the HTTPS port. If the device already accepts the certificate, the HTTPS Talk page opens by itself.
3. If not, it shows two ways. Do one of them once per device:
   * **Quick:** tap *Open the secure Talk page*, then *Advanced* and *Proceed* in the browser warning. The browser may ask again after some days.
   * **Lasting:** download and trust the VRHM certificate.
     * **Android:** tap *Download the certificate*; open Settings and search for *CA certificate* (usually Security > Encryption and credentials > Install a certificate > CA certificate); *Install anyway*; pick `VRHM-Talk-CA.crt`. A screen lock may be required by Android.
     * **iPad / iPhone (Safari):** tap *Download the certificate* and allow the profile; Settings > General > VPN and Device Management > install *VRHM Talk CA*; Settings > General > About > Certificate Trust Settings > switch it on.
4. On the Talk page, tap **Enable microphone** and allow it.

The Talk page itself is never served over plain HTTP to another device: while HTTPS is down, the redirect page says so and offers *Try again*. Each browser keeps the operator name per address, so it has to be typed again once on the HTTPS page.

**Certificates.** Made on the VRHM PC when the application starts, if missing, in `data\https` (never shipped):

* a local authority valid **20 years** (`ca.cer` public, `ca.key` private). This is the one a device trusts, once;
* a server certificate signed by it, valid 800 days (iOS refuses more than 825 days even under a trusted authority). It is replaced silently 30 days before its end and when the PC gets a new address or name. Devices have **nothing to do again**.

The private keys are encrypted for the Windows user who runs VRHM (DPAPI). The authority is limited to private network addresses, `localhost`, `*.local` and the names of this PC (critical name constraints), so it cannot vouch for a public web site. The page and the console (key `T`, then `H`) show its SHA-256 fingerprint, to compare before trusting it. A **new** authority, which every device must trust again, is only made when `data\https` is deleted or copied to another PC, when another Windows user runs VRHM, or when the authority has less than 801 days left.

**Firewall.** At the next start after the update (or after a port change) the usual setup prompt asks to create the rule `TalkHttps_Allowed`. HTTPS stays off until that step has run: listening earlier would make Windows show its own box, whose *Cancel* button blocks PowerShell for good. A Block rule on this port appears in the red firewall banner like the others.

**If it does not work**

* *The secure Talk page is not running on the VRHM PC*: restart VRHM on the PC and accept the firewall prompt. The reason is in the log (`HTTPS`) and in `GET /api/voice/config` (`https.lastError`).
* The port is used by another program: choose another `PTT.https_port`, then restart.

## Push to talk on / off per headset

Push to talk can be switched off for one headset: in the VRHM Companion app on the headset (*Push to talk*), on the Talk page (menu of the headset tile), in the headset settings page, or in the console (Voice menu, key `P`). It is on by default. An off headset stops any voice that is playing, shows *Talk off* on the Talk page and is left out of group and *All* talks. Listening to its microphone is not affected.

The headset owns the value and reports it (telemetry field `voiceEnabled`, Companion 1.7.1+). A change made from VRHM is stored in `app_kv` `headset_voice_enabled_<id>` and sent with `POST /voice/enabled`; when the headset does not answer, it is sent again in the answer to its next telemetry push. Between two changes, the most recent one wins. With an older Companion, only VRHM applies the switch.

## Audio loop (howl) protection

Two loops can squeal. *Voice loop*: headset speaker, operator microphone, headset speaker. *Listen loop*: PC speakers, headset microphone, Listen, PC speakers (with an operator talking, both join into a longer one). The browser echo canceller only knows what the PC plays itself, so it cannot see the first one.

1. The microphone is open only while the operator talks, and **without automatic gain**. Automatic gain turns the microphone up in every pause: measured with a Quest 3 next to the PC, it is what made the voice loop squeal (-8 dBFS sustained; -70 dBFS without it). `website/assets/voice_guard.js` levels the voice instead.
2. `voice_guard.js` (AudioWorklet) knows what it sent. It looks for it in what comes in, at any delay up to 3 s; when the sound comes back at the same delay three times in a row it lowers its gain so that it always comes back at least 10 dB weaker, and gives the gain back slowly (1.5 dB/s) once the loop is gone. A steady tone gets a notch. The page then shows *Audio loop: your microphone hears the headset...*. The stop line in the log tells how loud the loop was (`audio loop 3 dB held`).
3. **Echo cancelling.** The same file holds an echo canceller (one Kalman filter per frequency band, 130 ms of room, then a spectral gain for what the voice codec and the speaker changed). Once the delay is found it removes the returning voice: from the microphone (the reference is what the page sent before), and from each Listen (`external`: the reference is the operator's voice). It adds 10 ms. In the voice loop it only counts for 6 dB in the gain limit of point 2, because it learns from a signal that is also its own output.
4. Every Listen of a page is mixed through a second guard, so the Listen loop is held too, also when nobody talks.
5. Listen therefore stays on while the operator talks. If a loop is heard all the same, Listen is silent for the rest of that talk. *Mute Listen while an operator talks* (off by default) brings the old rule back: every Listen of the page is silent during the talk and 1.2 s after it. It also applies where the browser cannot run the canceller (plain HTTP page). A headset another operator talks to is silent too (their state is read once a second).
6. **Headset next to the operator** (`PTT.near_voice_reduction`, on by default; console Voice menu `N`). `website/assets/voice_near.js` uses what point 2 measures: when the voice comes back louder than -20 dB, the page finds the headset that sends it back and asks it (`POST /api/voice/reduce`, Companion 1.8.0+) to play this voice more quietly, below the minimum volume if needed. The other headsets keep their level. With several headsets, half of the suspects is lowered for about a second and the search goes on in the half that matters (6 steps for 40 headsets); a headset found before is recognized by its delay. The headset holds the lower level 15 s, then gives it back at 2 dB/s; the loop heard again lowers it again. The Talk page shows `Near you: -24 dB`. Needs the HTTPS page or localhost (AudioWorklet). Tried first and dropped: the headset recognizing the operator with its own microphone. While it plays a loud voice, the echo removal of a Quest 3 wipes out everything else.
7. The headset removes its own speaker sound from its microphone: about 30 dB on a Quest 3 with the `mic` source (`mic-voice-communication` was measured too and is not better).

8. **Listen to a headset next to the PC.** Whatever is said near that headset comes out of the PC speakers about half a second later, at full volume: the listener hears everybody there twice, also when no operator talks. No canceller can help, because the PC does not hear the first voice (its microphone is closed). So when a Listen starts, the Talk page plays a soft 0.6 s sweep (500 - 3000 Hz, -20 dB) and looks for it in each headset microphone. A headset that heard it is next to the PC: its Listen is turned down to -24 dB and the button shows *Near you: quiet*. One press gives the full volume back, one more stops. Measured with the speakers at 100 %: the sweep stands 14 - 30 times above the background, 4 times when nothing was played; it needs 8. A headset so close that its own sound loops loudly is also held at -30 dB by a guard per Listen (option `near` of `voice_guard.js`), checked all the time. Same switch as point 6. Not for a conference. With earphones on the PC the sweep is not heard, so nothing is turned down.

9. **Phone call: the operator microphone hears the PC speakers.** In a phone call the microphone stays open while the player is heard, so the player's voice would go PC speakers -> operator microphone -> back to the player, a moment later. Everything the page plays from the headsets also goes into one node (`VoiceClient.played()`), and an echo canceller on the microphone (`voice_guard.js`, option `external`, delays from 5 ms with `minLagMs`) takes it out of what is sent. The browser echo canceller does not always see sound played through WebAudio. Simulation: -20 dB of the echo removed, the operator voice kept (likeness 0.99); in Chrome: -33 dB.

`scripts/Test-VoiceGuard.js` simulates the loops (run by `Test-VoicePtt.ps1` when node is installed).

## Microphone

`website/assets/voice_client.js` is the operator side of push to talk, shared by every page that talks. A press opens the microphone, a release closes it, so the browser indicator is on only during a talk. The connection to MediaMTX stays open between talks and carries silence, so a press only waits for the microphone. *Hold to test* shows the level without talking. Each page publishes to its own path `ptt/op-<name>-<page id>`; `GET /api/voice/state` gives `path` (`ptt/op-<name>`, what the Stream Deck compares) and `voicePath`.

## Two ways to get the headset microphone

1. **The VRHM Companion app** (1.8.0 or later) sends the microphone itself: `AudioRecord` with the voice call source (the headset removes its own sound), 16 kHz mono, Opus 24 kb/s in 20 ms packets, RTSP over TCP straight to MediaMTX. Measured on a Quest 3 from a voice in the room to the speakers of the listening PC: about 330 ms; Listen starts in about 0.5 s.
2. **scrcpy** (`--audio-source=mic`) needs adb and nothing on the headset. Same measure: 395 to 470 ms; Listen starts in about 3.5 s.

`PTT.headset_mic_source` (configuration page, or Voice menu `M` in the console): `auto` uses the app and lets scrcpy take over when the app is missing, older than 1.8, refuses, or gives no sound within 3.5 s; `companion` or `scrcpy` forces one. After a failure `auto` starts with scrcpy for 5 minutes. An app that dies during a Listen is noticed after about 4 s and the Talk page starts it again through scrcpy. The Listen button shows the way in use (`VRHM app` or `scrcpy`); its tooltip says why the app was not used.

* A game may be in front: Android gives the microphone to the app because its accessibility service is on (the auto-approve service). The service also takes the `microphone` foreground type during the capture. The capture is not marked private, so the voice chat of a game keeps its microphone.
* Android gives zeros, not an error, to an app without the right to record: the app reports `silenced` (and no sound `heard`) and the server falls back.
* The permission `RECORD_AUDIO` is granted over adb when the app is installed, and at the first Listen of a headset updated another way.
* The microphone is on only while somebody listens. A stop that does not reach the headset is repeated in the answer to its telemetry (`micOn` / `micOff`), and the app stops by itself 20 s after it lost the server.
* A Listen sends all the time. Sending only speech (`speechOnly`) makes a browser take the silences for network delay: its buffer grew to 0.4 - 0.9 s.

## Listen to a group or to everyone

*Listen to ALL headsets* and the *Listen to <group>* button of each block start every headset that can be heard, in one request, and play them mixed with one level meter per headset. Offline headsets and headsets with push to talk off are left out and named. A second press stops them all. The captures start together (`Start-VoiceListenMany`), so several headsets take about the time of one. Console: Voice menu, `6`, then a headset id, `g<group id>` or `A`. Routes: `GET /api/voice/listen-target`, `POST /api/voice/listen` with `headsetIds`.

## Operators: global or one group

An operator is always in exactly one place: the *Global* section (talks to and hears everyone, a group or one headset) or one group (that group only). Both show the connected operators as chips; drag a chip to another place, or press Left / Right on it. Console: Voice menu, `O`. An operator in a group sees the talk and listen buttons of that group only, "all" means that group, and the server refuses a talk or a listen outside it, also from the capture pages and the Stream Deck. A new operator starts in Global. The place belongs to the browser, not to the name: a new name keeps it. Deleting the group puts its operators back in Global.

An operator placed in a group sees only that group: the Talk page says so in a banner at the top (*You are in Team A: only the headsets of Team A are shown*) with a **Back to Global** button (`POST /api/voice/operator/scope`, group 0).

**Offline headsets** (no ADB, grey dot) stay on the Talk page, dimmed, with a dashed border and their *Join call* disabled. The option *Show offline headsets* (on by default, kept per browser in `localStorage` `vrhm-talk-show-offline`) hides them; dragging still works for the visible ones.

*Connected* = a Talk page of that browser polled `GET /api/voice/state` (header `X-VRHM-Device`) in the last 75 s; closing the page removes it at once. An operator not seen for 30 days is forgotten.

Places, names and profiles are stored in the app_kv row `voice_operators` (`devices.<id> = {name, at, scope, role}`, `scope` = group id, 0 = Global). Every place rule goes through `Resolve-VoiceScopedTarget`.

**Profiles.** Each operator has a profile (`role`: `operator` by default, or `admin`). `$script:VoiceRoles` lists what each may do and `Test-VoicePermission` is the only check (web routes call it through `Test-VoiceRoutePermission`, 403 when refused). Every profile may do everything for now. A device id is not authentication: a real limit needs the login planned for later.

## Conference

The *Conference* switch of a group, or of the *Global* section, makes it a conference call: every player of the section hears the others, hands-free, and the operators placed there hear all of them. Operators still press Talk (or latch it); the players' voices go down meanwhile.

How it works: client to server, never headset to headset.

```
headset microphone (only while its player speaks) -> mic/<headset> -> mixer process -> conf/<key>/h<id>  -> that headset (everybody but itself)
                                                                                    -> conf/<key>/ops    -> Talk pages (everybody)
```

* **Speech only.** The Companion app sends its microphone from the first 20 ms block above the room noise until 0.4 s after the last one. Nothing is sent while nobody speaks, except one silent packet every 400 ms that keeps the connections open. What the echo removal leaves of the voices played by the headset (about -73 dB) does not count as speech.
* **The mixer** (`modules\voice\voice_mixer.cs`, run by `voice_mixer_host.ps1` in one hidden process for all conferences) plays the loudest `conference_max_speakers` voices, each brought to the same level. Headsets that do not speak receive the same packets; only a speaking headset gets a mix of its own, without its own voice. The process starts with the first conference, ends with the last one, and comes back by itself (VRMonitor slow tick) after a crash.
* **Format.** G.722 (16 kHz mono, 64 kbit/s, 20 ms packets) everywhere, coded by `VrhmG722` in the mixer and `G722.kt` in the Companion app. It adds about 1.4 ms per coding and needs no library. With packet headers one stream takes 70 to 90 kbit/s, and only while somebody speaks.
* **Players in the same room.** Two microphones that carry the same voice are recognised (correlation of the last 0.5 s): the weaker one is left out, and these two headsets play each other 26 dB lower for 60 s, so a player is not heard twice and no loop builds up.
* **Who is in.** The global conference wins over the ones of the groups (they show *Waits*). Push to talk off = stays out. The Companion app must be 1.8.0 or later. A headset that does not answer is asked again every 10 s and joins when it comes back.
* **Other sounds.** A Listen of a headset that joins a conference is stopped, and refused while it is in: its voice is in the conference. The voice of the other operators is not in what an operator hears.
* **Talk page**: the Call view has only the *Conference* switch; a speaking headset gets a green frame and a lit voice bar on its row. An operator hears the conference of their own section without pressing anything.
* **Console**: Voice menu, `C` (state, and on / off), `V` (number of voices).
* STOP ALL ends the conferences. They are off after an application start, and go on during a restart of the web server only.

Measured on an i7-13650HX with simulated headsets (part of one CPU core; packets and bandwidth as received by the headsets):

| Headsets | Speaking | Mixer | MediaMTX | Packets/s | Mbit/s |
|---|---|---|---|---|---|
| 40 | 1 | 2.8 % | 6.2 % | 440 | 0.6 |
| 40 | 7 | 13 % | 21 % | 2001 | 2.8 |
| 80 | 13 | 29 % | 42 % | 4001 | 5.5 |

Delay added by the PC: 21 to 40 ms, depending on where a packet falls in the 20 ms rhythm of the mixer; one packet more now and then when several players speak. The Wi-Fi was not part of this test.

## Announcement

While an announcement (or its start / end sound) plays, the operators hear none of the players of its headsets: `Start-VoicePtt -Announce` (and `Send-VoiceSound` for the `announce` / `announce_end` sounds, `-Hush`) marks the operator entry `hush`, `Get-VoiceHushedHeadsetIds` lists those headsets, `/api/voice/state` returns them as `hushedIds`, and the Talk page, the dock and the capture-page talk buttons set the gain of those players to 0 (`VoiceClient.setHush`). The conference mixers of those rows pause (`Test-VoiceAnnouncement`, which ignores an entry past its end). Everything comes back at the release.

The *ANNOUNCE* button (Global section, or the group the operator is placed in) is a talk, held or latched like the others, during which **only this operator is heard**: the conferences it reaches are silent, and the headsets play no other operator. It starts with the announcement sound (see *Sounds*; the station chime by default, heard by the announcer too, the microphone opens when it ends) and ends with the end sound (a roger beep by default), a minimum volume of 80 %, and the exclusive sound focus of the headset. Every Talk page shows a red banner with the name of the operator. Conferences go on by themselves at the release.

An announcement, and its sound, go only to the headsets connected at that moment (their VRHM Companion reported in the last 30 s): a disconnected headset is left out and does not get it when it comes back. With none connected the start answers *No connected headset in this target*. An operator placed in a group announces to that group only. The right to announce is the permission `announce` of the profiles. Console: Voice menu, `A` (PC microphone). Stream Deck: Push to talk key, *Talk to* = *Announcement*. API: `announce: true` in the target of `/api/voice/ptt/start` or `/api/voice/remote-ptt`.

## Sounds

Short sounds the players hear: before an **Announce** (station chime) and when it **ends** (roger beep), when a **conference starts**, and just before it **stops**. Each one is chosen on the config page (Push to talk, *Sounds*), in the console (Voice menu, `U`) or with `Set-VoiceSound -Kind announce|announce_end|conference_start|conference_stop -Id <id>`:

* `none`: no sound. `chime` (announcement only): the two short tones the headset app plays itself, as before.
* Built-in: `builtin:station` (Station chime), `builtin:twotone`, `builtin:bell`, `builtin:beep` (Radio beep), `builtin:rise`, `builtin:fall`. They are synthesized by ffmpeg (`aevalsrc`, notes defined in `$script:VoiceSoundBuiltins`) on first use, so no third-party audio is shipped.
* Uploaded: `custom:<id>`. MP3, WAV, OGG, FLAC or M4A, at most 3 MB, recognised by its first bytes (`Get-VoiceSoundFormat`), converted to 48 kHz mono WAV, cut at 8 s, loudness evened out (`loudnorm`). Stored on this PC in `data\voice_sounds` (git-ignored, never committed). Deleting one puts a choice that used it back to its default. Only upload sounds you have the right to play.

How it plays (`Send-VoiceSound`): an ffmpeg push of the WAV, paced by `arealtime`, with 1 s of silence in front so the headset is connected before the sound starts, to the operator path of the operator *VRHM sounds*, then `/voice/play` without the chime and with `maxSec`: the headset and the push end by themselves; the session leaves the state when its `until` passes. Conference start: after the mixer started. Conference stop: before the mixer stops. Announce: the Talk page asks `POST /api/voice/sound`, plays the same sound locally (1 s after the answer, with the headsets) and opens the microphone at once (`announce_wait_chime` off, default: the voice and the sound are heard together, the sound is sent exclusive so the announcement does not silence it), or shows *Chime...* on the Announce button and opens the microphone once the sound ended (`announce_wait_chime` on; a release meanwhile cancels the talk). The end sound is asked only once the talk ended, so it never cuts the voice. At the end of the announcement the page asks `POST /api/voice/sound` with `kind: announce_end` and plays the end sound locally. A Talk page that joined the conference plays the start and end sounds locally (`GET /api/voice/sound-file`).

## Remote control API

Everything an operator does on the Talk page can be driven over HTTP for the Talk page open under that operator name (one page per name; with several, the oldest answers). The page must be open with the microphone allowed. The commands are queued in app_kv `voice_remote_ptt` and applied by the page within about a second.

| What | Request (`POST /api/voice/remote-ptt`) |
|---|---|
| Join a place (phone mode: microphone open; walkie: hear only) | `{"operator":"Manu","action":"join","holdId":"deck-0001-join","target":{"type":"group","id":1}}` (`type` `all` with `id` 0, `group`, or `headset` with the headset id) |
| Leave it | `{"operator":"Manu","action":"leave","holdId":"deck-0002-leave"}` |
| Mute / unmute (phone mode, while joined) | `{"operator":"Manu","action":"mute","holdId":"deck-0003-mute"}` / `"action":"unmute"` |
| Call mode | `{"operator":"Manu","action":"phone","holdId":"deck-0004-mode"}` / `"action":"walkie"` |
| Hold to talk (key down, then a heartbeat every 2 s, then up) | `{"operator":"Manu","action":"down","holdId":"deck-k1-8f3a2c","target":{"type":"headset","id":10}}`, `{"operator":"Manu","action":"hold","holdId":"deck-k1-8f3a2c"}`, `{"operator":"Manu","action":"up","holdId":"deck-k1-8f3a2c"}` |
| Announcement (held) | as hold to talk with `"target":{"type":"all","id":0,"announce":true}` |

Answer: `{"ok":true,"seq":1797554300123,"path":"ptt/op-manu","error":""}`; 409 `{"ok":false,"disabled":true,...}` when push to talk is disabled (`down`, `join`); 400 on bad input.

What the page does now: `GET /api/voice/remote-ptt?operator=Manu` ->
`{"ok":true,"path":"ptt/op-manu","pages":["k1abc"],"commands":[],"state":{"joined":{"type":"group","id":1},"muted":false,"mode":"phone","talking":true,"at":"2026-12-18T01:40:02Z"},"seq":1797554300123}`
(`state` null = no Talk page open under that name). Who talks and who is heard: `GET /api/voice/state`. Without a Talk page (no microphone in the browser), `POST /api/voice/ptt/start` / `stop` with a PC push (console) and `POST /api/voice/listen` remain.

**Which operator is this computer?** The operator name belongs to the computer, so a Stream Deck on it does not ask for one: `GET /api/voice/my-operator` ->
`{"ok":true,"operator":"Merlin","device":"k1abc123","connected":true,"at":"2026-12-18T01:40:02Z"}`
= the operator of the Talk page most recently open on the same computer (same client address; `::1` and `127.0.0.1` count as one host). `connected` = that page polled in the last 30 s; `{"ok":true,"operator":"",...}` when no Talk page was ever open there (entries are kept one day). Each Talk page records its address with its remote poll (`GET /api/voice/remote-ptt` with `pageId`). Through the HTTPS port the address is the real client one: the TLS front drops any `X-Forwarded-For` / `X-Forwarded-Proto` a client sends and sets its own, and the server trusts that header only on a request coming from loopback. Stored in app_kv `voice_page_hosts`. Console: `Get-VoiceMyOperator -ClientIp '127.0.0.1'`.

Backend: `Send-VoiceRemotePtt` (queue), `Get-VoiceRemotePtt` (read, with `-PageState`), `Get-VoicePageState` / `Set-VoicePageState`.

## Join, mute, hold to talk

One place at a time per page: everybody, a group or a headset (`website/assets/vrhm_talk.js`, `joined`; `website/assets/ptt_button.js` on the captures).

* **Join** hears the place at once: the conference of the place while it runs (`conf/<key>/ops`), otherwise a Listen on each of its headsets. The Listens started by a join end with it (`ifUnused`); the ones that were on before stay. Without a conference the operator and the players hear each other, the players do not hear each other.
* **Start / Stop conference** (group or everybody): the players hear each other. Stop conference takes every operator out of it (each page leaves and shows a toast). A conference is heard only by the operators joined to its place.
* **Call mode** (`website/assets/call_mode.js`, two icon buttons on the Talk page, in the top bar of the Video Monitor and in the left column of `<name>[video].html`; kept in the browser, the other open pages follow at once) only decides how the microphone works once joined:
  * **Phone call**: the microphone is open while joined (talk source `call`), *Mute* to only listen. Joining starts muted (*Unmute me* to talk); the operator hears the team at once. An Announce sends the microphone even when muted and the mute state comes back at its end. A call ended elsewhere (Stop all, server) leaves the page joined and muted.
  * **Walkie-talkie**: *Hold to talk* (or the hotkey, or a Stream Deck hold) joins the place and opens the microphone while held: the operator and the players hear each other only while it is held, and the page leaves the place on release. `PTT.answer_tail_sec` (default 0) keeps hearing the players until they were quiet that long. A join made in walkie-talkie mode (Stream Deck) ends the same way.
* **Announce** (hold) is unchanged: the players' microphones are muted and they hear only the operator; a phone call goes on after it.

A headset ends a talk by itself 10 minutes after the last request, so the page renews a call every minute (`POST /api/voice/ptt/start` with `renew: true`, no chime). This also brings back a headset that restarted during the call. The answer `gone: true` means the talk is over on the server.

## Instant press (links kept ready)

ADR-0056. While voice is on (the Talk page is open, or voice is turned on on a capture page), the page keeps its voice path ready on the headsets it shows (online, push to talk on, in the operator's place, not in a running conference): `POST /api/voice/ready`, renewed every 60 s. Each headset then plays that path silently (no chime, game not lowered) and the page keeps its microphone open without sending it (the browser shows the microphone as in use; the Talk page says *Ready on N headset(s)*). A press only updates that session on the headset (talk options, chime) and routes the microphone: the voice is heard at once. A release puts the session back to silent instead of stopping it. A headset that does not take it is stopped as before. Closing the page releases everything (beacon); a page that died is cleaned after 150 s. STOP ALL forgets the ready links.

A ready session plays the whole operator path, so it is opened only on a headset whose headset app reports the telemetry capability `voiceReadyMute` (it keeps the ready session muted until a talk is meant for it). A headset app without it (every version up to 1.8) would play every talk of the page, whoever it is for, so it gets no ready link: a press opens its session as before (about 1 s), and only the targets hear it. Its microphone can still be kept ready.

**One call per operator in a browser.** Every open page of the same browser (the Talk page, the Video Monitor, a headset video page, same address) shares its call over a BroadcastChannel (`CallMode.link` in `assets/call_mode.js`). Another tab shows that call as its own: Leave call with the timer and Mute on the headset (or place) called, and on every headset an *Everybody* or group call covers, an *In call: <place>* button (pressing it leaves that call). Its buttons act on the page that owns the microphone; a Join in another tab moves that call. A page that closes ends its call (as before); one that stops answering is forgotten after 6 s. Pages opened on two different addresses (http://localhost and https://<ip>:8443) cannot see each other. The *No sound from your microphone* warning only shows when the microphone has given no sound at all since it opened (a phone call is mostly listening), and the microphone stays open between talks only where a headset really keeps the path ready.

**Players' microphones (ADR-0059).** With `PTT.ready_player_mics` (default on), each ready headset whose headset app is 1.8 or newer also keeps sending its microphone (`mic/<name>`), unheard and never recorded, so a walkie-talkie press or a Listen hears the player from the first word. A headset without the app, with an older app, in a conference or with answers being recorded is not kept ready (it starts on the press as before).

## Push to talk on the captures

`website/assets/ptt_button.js` puts a *Join call* button at the bottom of each tile of `video_monitor.html` and of the `<name>[video].html` page, with the same operator name, microphone and call mode as the Talk page of that browser. Joined, it shows *Leave call m:ss*, the level of the player and the delivery dot, and a second button next to it: *Mute* (phone call) or *Hold to talk* (walkie-talkie). The player plays in the page (`VoiceClient.playMic`, with the voice of the operator cancelled and the level evened out, `PTT.listen_agc`). A silent stream for 10 s is opened again; a tile gone for 3 s leaves the call.

**Voice on / off.** *Talk* in the top bar of the Video Monitor, and the walkie-talkie button in the left column of `<name>[video].html`, turn voice on or off on that page. **Off by default**; the choice is kept in the browser. Only when it is on are the talk buttons shown and the links kept ready (ADR-0056). Both only exist while push to talk is enabled.

**Call mode.** Phone call: *Join call* / *Leave call* and *Mute*, as described above. Walkie-talkie: one **Hold to talk** button per tile: the player is heard and the microphone is open only while it is held (`PTT.answer_tail_sec` can keep the player heard after the release).

## Warning sign of a headset

The dot of a headset tile on the Talk page is grey when the headset is offline and green when talk can work. An online headset that cannot (fully) talk gets an amber warning sign; hover or tap it for the reason and what to do: push to talk off on it, Companion app not installed, not answering, attached to another VRHM server, or older than 1.8.0. A running or failed automatic update is named too. Server: `Get-HeadsetVoiceIssue`, fields `ptt_issue` and `ptt_issue_text` of `/api/headsets-status`. Console: Voice menu, `9`.

## Offline headsets in a target

The server calls every headset of a target at the same time and waits for those that reported in the last seconds (and, on a stop, for those that accepted the talk). The others get 120 ms to answer instead of the whole `companion_timeout_ms`, so a talk to a group or to all headsets starts and stops as fast as a talk to one headset, also when some are switched off. A single headset always gets the whole timeout.

## Operator name

A browser without an operator name gets a random one from the server (*Zeus*, *The Architect*...) that no other device has, and keeps it. The dice button draws another; a typed name replaces it, with a warning when another device is using it now. Names are kept per device in `app_kv` `voice_operators` (`POST /api/voice/operator {device, name, not}`), 30 days after the device was last seen.

**Random operator names.** The names the dice draws from are in the database, table `voice_operator_names` (migration `015_voice_operator_names.sql`, seeded once with the built-in list, `$script:VoiceOperatorNames`). They are edited on the configuration page (*Talk* section, *Random operator names*: remove a name with its x, type one and press Add or Enter, *Restore default names* puts the built-in list back after a confirmation) and in the console (Voice menu, key `D`). A name has 1 to 32 characters, without `< > & " \`, a backquote or a control character, and is unique whatever its case. Removing a name does not rename a device that uses it; the last name cannot be removed, and an empty table falls back to the built-in list. API: `GET /api/voice/operator-names` -> `{ok, names, isDefault, defaults, maxLength}`; `POST /api/voice/operator-names {name}` (400 when invalid or already listed); `POST /api/voice/operator-names/delete {name}` (404 unknown, 400 the last one); `POST /api/voice/operator-names/reset {}` -> `{ok, count}`. The three POST routes need the `groups.edit` permission.

## Stream Deck

The Stream Deck plugin has a **Push to talk** key (see `docs\streamdeck.md`). The voice always comes from the browser microphone of the PC where the Talk page is open, so the key does not talk by itself. A remote talk is a **lease**:

* Each key press creates a random `holdId`. `POST /api/voice/remote-ptt {operator, action, holdId, target}` queues `down` (start, needs the target), then `hold` (heartbeat, every 1.5 s while the key is held) and finally `up`, all with the same `holdId`.
* The queue is the `voice_remote_ptt` value of `app_kv`: per operator path at most 32 commands, none older than 30 s, each with a strictly increasing `seq`; a heartbeat replaces the previous one of its `holdId`; when the cap is hit heartbeats are evicted first, then key downs, an `up` only as a last resort. Writing moves the `app_kv` change counter, which the SSE channel (`/api/events`, `live_events.js`) already broadcasts as a nudge.
* The Talk page whose operator name matches (same `ptt/op-<name>` normalisation) reads `GET /api/voice/remote-ptt?operator=&after=&pageId=` (nudge reads limited to 4 per second; without the push channel it polls every 1.5 s, every 1 s while a remote talk is held) and runs the same press / release code as its own buttons (`startTalk` / `stopTalk`, ordered requests, stop on failure). It stops **only the talk whose `holdId` matches** the `up`, so a second key, a settings edit or an operator rename during a hold cannot release or hijack another talk.
* **Release rules** of a remote talk: the matching `up`; no heartbeat of its `holdId` for 5 s (`REMOTE_LEASE_MS`: a lost `up`, a plugin crash or an unplugged deck ends within seconds); the PTT maximum duration (`maxTalkSec`, 10 min); no successful read of the queue for 7 s (`REMOTE_LINK_LOST_MS`). The lease check runs from a Worker timer, so a hidden tab with throttled timers cannot delay it (without Worker support a talk is released when the tab has been hidden longer than the lease). A key down older than 5 s when read is ignored; the first read after a page load only replays commands from the last 2 s. A queue that cannot be read answers 500 (never an empty queue).
* The plugin sends the `up` with the cfg and `holdId` the press started with and retries in the background (backoff up to 2 s, 30 s at most); a key that leaves the deck screen while held also sends it.
* The Talk page must be open under that **operator name**, with the microphone already allowed in the browser (the field is locked while talking). It may be in a background tab or an unfocused window (focus loss and a hidden tab do not release a remote talk). A page not open, or without a microphone, never starts: the plugin checks `GET /api/voice/state` about 1 s after the key down and shows an alert key when the operator is not talking within 4.5 s.
* A local press on the page (button or hotkey) is never overridden by a remote key down.
* **Two pages, one operator name:** each page sends a random `pageId` with every read; the server keeps the live pages (seen within 10 s) per operator path in the same `app_kv` value and returns them oldest first (`pages`). Only the first page (the owner) answers key downs; the others show the banner *Another Talk page uses this operator name*.
## Console

Main screen, key `T` (Talk): list groups with members, create / rename / recolour / delete a group, set members (headset ids), listen to a headset on/off, send a test tone (1 kHz, Opus, to `ptt/op-console`), talk from this PC microphone (DirectShow device chosen from `ffmpeg -list_devices`, any key to stop; while talking a line shows which headsets hear you, refreshed every 0.7 s, `Format-VoiceDeliveryText`), show the state, tablet and phone access over HTTPS (key `H`: running or not, address to open, certificate fingerprint), sounds (key `U`: the announcement and conference sounds, add, delete or play a sound), stop everything.

## Companion API contract (headset side)

All requests carry the fleet token in the `X-VRHM-Token` header like the other Companion POST routes. Default Companion port.

* `POST /voice/play` body `{ path, rtspPort, transport, chime, duck, duckLevel, allowCapture, jitterMs, minVolumePct }`. The headset opens an RTSP player on `rtsp://<this server>:<rtspPort>/<path>` over `transport`, with a jitter buffer of `jitterMs`. Answer `{ ok: true }` or `{ ok: false, error }`.
* HTTP 403 from `/voice/play`: push to talk is off on this headset.
* `POST /voice/enabled` body `{ enabled }`: push to talk on / off; answers `{ ok, enabled }`. `GET /voice/status` carries `enabled`, and `minVolumePct` / `boostDb` per session.
* `POST /voice/stop` body `{ path }` stops that path; no path or `path: "*"` stops whatever is playing (used by the emergency stop). Answer `{ ok: true }`.
* `GET /voice/status` -> `{ ok, sessions:[{ path, state, packets, lost, underruns, lastPacketAgoMs, levelDb, ... }] }`. `levelDb` (Companion 1.5.1, versionCode 18) is the output peak in dBFS over the last 200 ms window (-90 for silence, null when no audio for 1 s); an older Companion has no `levelDb` and a playing session then counts as heard. A Companion without the voice routes answers HTTP 404: the start reports *update the VRHM Companion app on this headset* instead of `HTTP 404`.

The request does not carry the server address: the Companion uses the address of the server it reports to.

`POST /voice/reduce` `{path, db, holdMs}`: plays this voice `db` lower (0 to -40) for `holdMs` (at most 60 s), then gives it back at 2 dB/s; 0 = at once. Answers `{ok, playing}`. `GET /voice/status` has `reductionDb` per session. `/voice/play` also takes `exclusive` (the other voices are silent meanwhile) and `conference` (silences are expected: the game goes down only while somebody speaks, and another talk lowers this voice). Companion 1.8.0+.

`POST /voice/mic/start` `{path, rtspPort, speechOnly, codec}` (`codec`: `opus`, or `g722` for a conference) sends the microphone to `rtsp://<VRHM server>:<rtspPort>/<path>` (409 with the reason when it cannot), `POST /voice/mic/stop` ends it. `GET /voice/status` has `mic`: `{active, permission, path, connected, packets, dropped, levelDb, speaking, heard, silenced, captureDelayMs, encoderDelayMs, error}`. Companion 1.8.0+.

## Limits

* The talk start needs the Companion app with the voice feature on the headset; an older Companion answers an error and is reported as failed in `results`.
* Listening needs MediaMTX enabled and a streaming capture mode (not `LocalWindow`). The start takes about 1.3 s (scrcpy pushes and starts its server on the headset). scrcpy is started with `--no-video --no-control --no-playback --audio-source=mic --audio-codec=raw --record-format=wav`: scrcpy writes its recording through a 32 KB buffer, so a 16 KB/s Opus stream reached the pipe in one burst per second (about 1 s of added delay); raw PCM (192 KB/s) fills it every ~170 ms (measured packet gaps 80-100 ms). ffmpeg encodes it to Opus 48 kb/s with 10 ms frames, `-application lowdelay`, no probing and flushed packets; the page asks the browser for the smallest jitter buffer (`jitterBufferTarget` / `playoutDelayHint` = 0). The `.mka` recording (`record_player_answers`) holds the same Opus; `--no-window` must not be added (it crashes scrcpy 5.0.1 with `--no-video`). No `adb reverse` tunnel is used.
* The Companion is expected to end a talk session by itself after 10 minutes (`maxTalkSec`).
* The Talk page cannot publish the operator voice from a plain HTTP page opened over the network: use HTTPS (see *HTTPS for tablets and phones* above).
* The test tone and the PC microphone push publish through ffmpeg on the VRHM PC (needs `ffmpeg.exe` and a running MediaMTX); the browser microphone is published by the Talk page itself.

## Headset voice levels (Talk page sliders)

Two levels: **Speaker** (how loud the operator voice plays in the headsets, `PTT.headset_speaker_pct`) and **Mic**
(how loud the operators hear the players, `PTT.headset_mic_pct`). They are set at three places, the most precise wins:

1. **Headset** (Groups view, *Own levels* switch of the row): only that headset.
2. **Team** (Groups view, *Team levels* of the block): every headset of the team without its own levels.
3. **Global** (My settings, *My levels*): everybody else.

Turning *Own levels* off removes the headset values, so it follows its team (or the global values) again. The values
are on the server (`app_kv` row `voice_levels` = `{headsets:{id:{speaker,mic}}, groups:{id:{speaker,mic}}}`), so every
tab and every operator sees the same.

- A speaker change reaches the voices playing now (talks and ready links): the same `/voice/play` is sent again
  without the chime (`Update-VoiceSpeakerLive`). Announcements keep their own floor (80 %).
- A conference plays at the speaker level of each headset.
- The mic level is a gain in the page that plays the player (0 to 200 %).
- API: `GET /api/voice/levels` (`{speaker, mic, headsets:[{id,speaker,mic}], groups:[{id,speaker,mic}]}`),
  `POST /api/voice/levels {headsetId (0 = all) | groupId, kind: speaker|mic, value}` or `{headsetId | groupId, reset: true}`;
  the levels are also in every `/api/voice/state` answer.
- Console: Voice menu, key **L** (a team is typed `G<id>`, e.g. `G2`).
- A client that still saves `PTT.min_voice_volume_pct` (Stream Deck **Voice min -/+**) sets the global speaker level.
