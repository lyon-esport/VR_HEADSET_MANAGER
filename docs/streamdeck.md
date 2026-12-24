# Stream Deck plugin

The **VR Headset Manager** Stream Deck plugin drives the headset fleet from an Elgato Stream Deck.
It only uses the VRHM web API (the same one the web pages use), so it works from the VRHM PC or
from any other PC on the network.

## Install

**On a PC that has only the Stream Deck app** (no VRHM), the easiest way is the
**VRHM Headset Toolbox** (`VRHM-Headset-Toolbox.exe`, from the *+ add new headset* panel or the
Kiosk Screens page): option **[4] Stream Deck plugin** (or `VRHM-Headset-Toolbox.exe -streamdeck`)
downloads the plugin from the server, opens it in Stream Deck (click **Install**), and sets the
**VRHM server** of the plugin to that server, so step 4 below is done for you. Run it again after
a VRHM update to update the plugin.

By hand:

1. Open the web interface, **Help** page, *Documentation & Resources*, and download
   **Stream Deck plugin** (`VRHM-StreamDeck.streamDeckPlugin`).
2. Double-click the file. Stream Deck (7.1 or newer) asks to install the plugin and its
   profiles: accept.
3. Stream Deck switches to the **VRHM Main** profile.
4. When Stream Deck runs on **another PC** than VRHM: select any VRHM key, and in its settings
   set **VRHM server** to `http://<VRHM PC address>:8080`. This setting is shared by every key.

## Main page (15-key Stream Deck)

Four headset columns, then a navigation column. Column 1 = first headset of the VRHM list, column 2 =
the second, and so on (the list order of the web pages). A column with no headset is black.

| | Columns 1 to 4 (one headset each) | Column 5 |
|---|---|---|
| Row 1 | Headset status: name, state, battery. Press = headset page | **Config** (gear): opens the config page |
| Row 2 | Recording state (can be changed, see below). **Press**: snapshot of the stream. **Hold**: recording on / off | Black, unassigned |
| Row 3 | Timer of the headset. Start / pause / resume. **Hold**: stop and reset | **Page** `1/2`: press = next 4 headsets, **hold** = previous page (from page 1 to the last). Black with 4 headsets or fewer |

The deck reopens on the page and headset it was left on (plugin global settings).

**Config page** (gear): *Back* | *Server* (green ONLINE with the VRHM version, red OFFLINE; press =
check again) | *Talk* (opens the Talk groups page) | black | *Plugin* (plugin version; press = reload:
polls restarted, Talk page found again).

Status colours: grey = off, amber = answers ping but no ADB, green = ready, blue = live (capture
running), purple = capture starting. A red frame and dot = recording. While live, the key shows
the icon of the running game instead of "LIVE" when VRHM has one. A headset **on battery** (not
plugged) blinks: orange frame, battery level in bold red; the frame is red when the battery is
under the low level of the VRHM configuration (*Monitoring > headset battery warning level*).

Row 2 can do something else: select the key, and in its settings pick another **Command**, for
example *Capture start / stop* or *Snapshot to recordings folder*.

## Headset page

Opened by a status key; every key acts on that headset.

| | | | | |
|---|---|---|---|---|
| Home | Status (press = refresh) | Reset UI view | Apps | Close running app |
| Sound manager (page) | Talk to this headset (hold) | Brightness - | Brightness + | Capture start / stop |
| Settings | Capture profile | Send to kiosk | Reboot (hold) | Shutdown (hold) |

- **Sound** opens the *Sound manager* page (below). **Talk** is a Push to talk key set to
  *The selected headset*: hold it to talk to this headset through the Talk page of this PC.

- **Settings** (gear) opens a page with the headset settings of the web *Configure* window,
  read from the headset when the page opens (a few seconds):

  | | | | | |
  |---|---|---|---|---|
  | Back | Guardian on / off | Guardian setup | Side double tap on / off | Wide hand tracking on / off |
  | Keep awake on / off | Sharpening off / CAS / MQSR | Refresh rate (opens the rate page) | OTA updates allowed / blocked | Re-apply after reboot |
  | Reload | | | | |

  Green = on. *n/a* = the headset cannot report or change it (e.g. a Pico). Most of these last
  until the headset restarts; turn on *Re-apply after reboot* to have VRHM put them back.

  **Refresh rate** opens the *VRHM Refresh rate* page: Back, then one key per refresh rate the
  headset supports (in its order, up to 9), the current one in green. Press a rate to set it.

- **Capture profile** (shows the current view and eye) opens a page: top row = Back, eye **Left**, **Right**, **Merged** (only on
  models with an eye merge calibration; merged sets 30 fps when the profile asked for more),
  rows 2 and 3 = one key per view of the headset model. Each view key draws the shape of the
  picture it sends (square, portrait, wide rectangle...); fullscreen is a wide rectangle
  holding the two eyes. The current eye and view are blue with a green
  frame. The page stays open so both can be changed; Back returns to the headset page.

- **Apps** opens a page with the favourite apps of the headset (set in the web Apps manager).
  Press one to launch it.
- **Send to kiosk** opens a page with the kiosk screens. Press one to show the headset's video
  page on it.
- **Reboot** and **Shutdown** need a long press, to avoid an accident.
- Volume and brightness change by 10 % per press (setting *Step*).

## Push to talk

The **Push to talk** action (UUID `com.lyonesport.vrhm.ptt`, in the *VR Headset Manager* category) talks to all headsets, a group or one headset, or makes an **announcement** (*Talk to* = *Announcement*: conferences and the other operators are silent while you speak). It does not use the Stream Deck PC microphone: the key makes the **VRHM Talk page** (menu Config > Talk) of an operator station talk, so the voice is the browser microphone of the PC where that page is open. Details: [Talk - technical](talk-technical.md), *Voice paths*.

Key settings:

| Setting | Meaning |
|---|---|
| Talk to | *All headsets*, *A group*, *One headset*, *The selected headset* (headset page) or *The Sound manager target* (Sound manager page). *Announcement to all* is kept for keys made before 1.1.3. |
| Target | Group (from the Talk page groups, `GET /api/voice/groups`) or headset (the VRHM list). Filled from the server. |
| Operator station | Empty (default): the Talk page open on **this computer**, found by the server from the caller's address (`GET /api/voice/my-operator`; on an older server, the only connected Talk page). Type an **Operator name** only to drive the Talk page of another PC (the match ignores case, accents and punctuation like the path does). |
| Announcement | Ticked: only this operator is heard by the target (conferences and other operators are silent). |
| Mode | **Hold**: key down = talk, key up = stop. **Latch**: each press toggles. *Default* follows the VRHM *Latch mode* setting (`PTT.latch_mode`). |

On the operator station: open the Talk page, type the operator name, press *Enable microphone* and allow it. The page can stay in the background (a remote talk is not cut by a focus change or a hidden tab). Use one page per operator name.

Key colours: **grey** idle (HOLD or LATCH), **amber** waiting for the Talk page (or this operator talks to another target), **red with white frame** talking, **purple** another operator talks to this target (its name is shown), dark *NO TALK PAGE* (no Talk page open on this PC), *SET UP* / *NO TARGET* (target missing), *DISABLED* (push to talk off in the configuration), *OFFLINE* (server unreachable).

Feedback: after a key down the plugin checks `GET /api/voice/state`; when this operator shows as talking within about 1 s (up to 4.5 s) the key shows the OK mark, otherwise an **alert** (no Talk page with that operator name is connected, microphone not enabled, push to talk disabled, no headset reached, server unreachable). The key up is **always** sent, even when the key down failed. In latch mode a failed start is cancelled at once.

Lease and safety: every key press is a *lease* with its own id. While the key is held the plugin sends a heartbeat every 1.5 s and the Talk page drops the talk about 5 s after the last one, so a lost key release, a plugin crash or an unplugged deck ends the talk within seconds (not after the 10 min maximum). The key release carries the id of its own press: another key, a settings change in the inspector or a key that leaves the screen cannot stop or hijack a different talk (a key that leaves the screen while held releases its talk). The release is retried in the background for up to 30 s. The Talk page also releases at the PTT maximum duration (10 min) or when it cannot reach the server for 7 s.

Two Talk pages open with the same operator name: only the oldest answers the deck and the other shows a warning. The operator name field of the Talk page is locked while a talk is active.
## Talk pages

Action `com.lyonesport.vrhm.sound` (profiles *VRHM Groups*, *VRHM Talk*, *VRHM Sound*, *VRHM Levels*).
Every key that acts is a command to the **Talk page open on this PC** (`POST /api/voice/remote-ptt`:
join / leave / mute / unmute, talk and announce leases), so the deck does exactly what the page's own
buttons do, and the keys show what the page reports (`GET /api/voice/remote-ptt?operator=`). Join, Mute,
Talk and Announce are on the bottom row so a finger slipping off a held key leaves the deck instead of
pressing another key.

**Groups** (config page > *Talk*): *Back*, then one key per Talk group in the app's order and **colour**
(name and `n/m online`; white frame = in that call), then **ALL** (grey, `n online`). A press opens the
call page of that group (or of all headsets).

**Call page** (a group or all):

| | | | | |
|---|---|---|---|---|
| Back | Target (name, colour, online) | | | Levels |
| Headset 1 | Headset 2 | Headset 3 | Headset 4 | Headset 5 |
| Join / In call | Mute | Talk (hold) | Announce (hold) | |

- **Headset 1..5**: the headsets of the target, green online / grey offline (view only).
- **Join**: grey *JOIN*; green *IN CALL* (press = leave); amber when in another call (press switches).
- **Mute**: dark *no call* when not in a call; red *MUTED* (press = unmute).
- **Talk** / **Announce**: Push to talk keys (*The Sound manager target*, hold).

**Sound** (opened by *Sound* on the headset page, acts on that headset):

| | | | | |
|---|---|---|---|---|
| Back | Headset name | | | Advanced |
| | | | | |
| Talk (hold) | Announce (hold) | Join / In call | Mute | |

**Levels** (*Levels* on a call page, *Advanced* on the Sound page): one row per level, `-` value `+`
(step 10). The value key has the group colour.

| | | | | |
|---|---|---|---|---|
| Back | Voice - | Voice % | Voice + | |
| | Mic - | Mic % | Mic + | |
| | Sound - | Sound % | Sound + | |

- **Voice** = the headset speaker level of the Talk page and **Mic** = the headset microphone level
  (`POST /api/voice/levels`, the same values as the Talk page *Groups* sliders: a headset's own value,
  else its group's, else the global one).
- **Sound** = the headset volume (`POST /api/headset-settings/apply`, each headset of a group; the
  value shown is their average).

A press that does nothing shows why for 3 s instead of the bare alert: *NO TALK PAGE* (no Talk page
open on this PC: menu Config > Talk, enable the microphone), *NOT IN CALL* (Mute outside a call),
*OFFLINE* (server unreachable), *NO ANSWER* (the server refused or the page did not confirm in time),
*NO TARGET*. Each also writes one warning line in the plugin log.

STOP ALL, the walkie / phone key, add-to-group and the per-headset talk keys were removed from the deck
in 1.2.0 (they stay on the Talk page). Keys of those kinds left on an old page draw black.

## Snapshot

The *Snapshot* command saves one picture of the stream (what viewers see) as a PNG in the
recordings folder: `<record folder>\<date>\<headset>\<headset>_<time>.png`. When the headset
is not streaming, a direct capture of the full headset picture is taken instead (a few seconds).
Snapshots are not listed on the Recordings page.

The same action exists in the console (headset panel, key `P`) and in the API
(`POST /api/headset-snapshot` with `{"id": <headset id>}`).

Since plugin 1.0.1 every POST sends the header `X-VRHM-Action: power`, which the power routes require ([Power API](power-api.md)): with an older plugin the headset **Reboot** and **Shutdown** keys answer an error. Install the plugin shipped with this VRHM version again.

## Building the plugin (developers)

Sources: `StreamDeck\vrhm-plugin\` (TypeScript, Elgato SDK). Build:

```powershell
.\scripts\Build-StreamDeckPlugin.ps1            # build + pack to website\headset-toolbox\
.\scripts\Build-StreamDeckPlugin.ps1 -Link      # also link into Stream Deck for testing
```

The build runs in `%LOCALAPPDATA%\VRHM\streamdeck-build` (not on the shared drive). Template
profiles are generated by `StreamDeck\tools\New-VrhmProfiles.ps1` and the static icons by
`StreamDeck\tools\New-VrhmPluginIcons.ps1`.
