# Configuration reference

[← Back to documentation home](index.md)

## Where the configuration lives

- Runtime configuration: **`config\config.json`** — created automatically from the template on first run
- Template with defaults: `templates\config\config.json`

Two ways to edit:

1. **Web interface (recommended)** — **Config → App Configuration**. Changes are saved automatically; streaming-related changes restart the affected services on the fly, other changes may require an application restart.

   ![App Configuration page](pics/web_app_config.png)

2. **Directly in `config\config.json`** — the same page has an **Edit config.json** button. If the file becomes invalid JSON, the console offers to retry, restore the template, or quit at next startup. **Reset to Template** restores all defaults.

## Ports summary

| Port | Protocol | Used by | Config key |
|---|---|---|---|
| 8080 | HTTP | Web interface & API | `WebServer.port` |
| 8554 | RTSP | MediaMTX stream output | `mediamtx.rtsp_port` |
| 8888 | HTTP | MediaMTX HLS output | `mediamtx.hls_port` |
| 8889 | HTTP | MediaMTX WebRTC/WHEP output | `mediamtx.webrtc_port` |
| 9997 | HTTP | MediaMTX API | `mediamtx.api_port` |
| 5555 | TCP | ADB over WiFi (on the headsets) | `ADB.adbPort_default` |

> [!NOTE]
> At startup VRHM checks that every port it needs is actually free. If one is taken by another program, an interactive resolver proposes to pick the next free port (and saves it back to the config), enter one manually, or kill the offending process.

## Section by section

### `language`

`en-US` (default) or `fr-FR`. Interface language for console messages.

### `Paths`

Legacy file names (`known_headsets.csv`, `known_apps.csv`) from before the database. The data itself now lives in the database (`database` section); these names are kept for the import/export tools. Normally never changed.

### `apk`

Location and package name of the bundled [oculus-wireless-adb](https://github.com/thedroidgeek/oculus-wireless-adb) APK that VRHM can install on a headset to enable ADB over WiFi without a cable.

| Key | Default | Description |
|---|---|---|
| `adbAutoEnableFolder` | `ADB Wireless activator` | Folder under `sources\` holding the ADB auto-enable app APK. Falls back to `adbWirelessActivatorFolder` when absent |
| `adbAutoEnableApk` | `eu.project_simple.adbautoenable-3.0.0.apk` | APK file name of the retired ADB auto-enable app (replaced by the VRHM Companion) |
| `adbAutoEnablePackageName` | `eu.project_simple.adbautoenable` | Android package name, used to detect whether the app is already installed on the headset |
| `adbAutoEnableOffered` | `false` | `true` offers the retired ADB auto-enable app for install again and stops its automatic removal |

### `companion`

| Key | Default | Description |
|---|---|---|
| `auto_update_mode` | `install_update` | Automatic install / update of the VRHM Companion app on the registered headsets: `install_update`, `update` (only where it is already installed) or `off`. Each headset can be left out in its settings |

### `Logging`

| Key | Default | Description |
|---|---|---|
| `debugLevelToFile` | `SUCCESS` | Minimum severity written to `logs\<COMPUTER>\log_<date>.txt` and shown in the console |
| `logRetentionDays` | `30` | Log files older than this are deleted at startup |

Levels: `DEBUG` < `INFO` < `SUCCESS` < `WARNING` < `ERROR` < `NONE`.

### Feature switches

Turn off what you do not use. A disabled feature shows no menu, tab or button (web pages, console), runs nothing in the background and refuses its web requests. Its data is kept, so turning it on again brings everything back. No restart needed.

| Key | Default | Turns off |
|---|---|---|
| `Kiosks.enabled` | `true` | [Kiosk screens](kiosk-screens.md): page, cast buttons, power options, reachability checks and screenshots |
| `PTT.enabled` | `true` | [Talk](talk.md): page, tab, buttons and every communication. The HTTPS site stays on (`PTT.https_enabled` turns it off) |
| `VideoQualityAutomation.enabled` | `true` | [Video Quality Automation](vqa.md): recommendations, auto-apply and their panel. The Monitoring page stays |
| `Apps.enabled` | `true` | [Applications management](apps-manager.md): pages, launch buttons, installs and the periodic application scan. The running application stays shown |

Where: the first switch (**Enabled**) of the section in **App Configuration**, or the console **C** Config, then **F** Features. `GET /api/features` returns the four states.

### `VRMonitor`

| Key | Default | Description |
|---|---|---|
| `refresh_timer` | `5` | Headset polling interval in seconds |
| `networkDiscovery.enabled` | `true` | Background LAN sweep that finds headsets whose serial is not registered yet (proposed in "Discovered devices") and heals an address that changed (DHCP). Applies on the next monitor cycle, no restart |
| `networkDiscovery.interval_sec` | `60` | Seconds between two sweeps (minimum 10) |

### `Console`

| Key | Default | Description |
|---|---|---|
| `live_refresh_sec` | `5` | How often the console main screen and the headset panel redraw their status header and headset table while nothing is typed. `0` turns it off; values under 2 are raised to 2. Applies on the next console reload (F5) or restart |

### `ComputerMonitoring`

CPU/RAM/GPU/drive statistics collection: refresh interval (`refresh_timer_sec`, default 60) and output file name. Shown on the [Monitoring page](web-interface.md#monitoring).

### `VideoQualityAutomation`

All thresholds and switches of the automatic quality mitigation — explained in detail on the [Video Quality Automation](vqa.md) page.

### `ADB`

| Key | Default | Description |
|---|---|---|
| `folder` | `scrcpy\scrcpy-win64-v...` | scrcpy/ADB binaries folder inside `sources\` (the scrcpy release bundles `adb.exe`, so this always holds the same value as `scrcpy.folder`) |
| `adbPort_default` | `5555` | Classic WiFi ADB (tcpip) port, 1-65535 (an invalid value falls back to 5555) |
| `wifi_classic_enabled` | `true` | Search for headsets on classic WiFi ADB (`adb tcpip`). If both WiFi modes are disabled, classic is forced back on with a warning. Also controls the background LAN discovery: when off, the port sweep does not run. Without it a headset on another subnet or VLAN is not found by discovery |
| `wifi_tls_enabled` | `true` | Search for headsets advertising ADB over TLS (Wireless debugging, random port found through mDNS). Also controls the background LAN discovery: when off, mDNS is not queried and no TLS endpoint is published. mDNS only crosses ONE layer-2 segment, so a headset on another VLAN is found by IP only, in classic mode. A TLS headset this PC was never authorised for (USB authorisation once) is skipped, not reported as an error |
| `wifi_preferred_mode` | `auto` | `auto` (no preference), `classic` or `tls`. **auto**: each headset is reached in whatever mode answers, classic first when both do, and nothing is ever switched. **classic** / **tls**: a headset reachable only in the other mode is switched to the preferred one (`adb tcpip <adbPort_default>` over the TLS session, or Wireless debugging turned on over classic); screen casting and every ADB request then use it, the other mode staying the automatic fallback. A preferred mode that cannot be enabled on a headset is given up after 3 attempts (one warning, shown on the DIAG page) until the preference changes, the headset reboots or the app restarts. A running capture follows `scrcpy.usb_switch_mode` (`stable`: never while recording). With only one mode enabled there is nothing to prefer. The three `wifi_*` keys apply on the next monitor cycle, no restart; a change re-checks every headset at once (ADR-0034, ADR-0037) |
| `prefer_usb` | `true` | When a known headset is cabled to this PC, use USB for every ADB call and for the scrcpy capture, and fall back to WiFi when the cable drops. `false` keeps everything on WiFi. Takes effect after an application restart |

Each scrcpy version lives in its own folder under `sources\scrcpy\`, so several can coexist; this key selects the active one. Switch versions from the web UI (Configuration -> Advanced) rather than editing it by hand.

### Headset Capture Profiles (`scrcpy`)

| Key | Default | Description |
|---|---|---|
| `folder` | `scrcpy\scrcpy-win64-v...` | Same value as `ADB.folder` above |
| `recordFolder` | `C:\DATA\MEDIA\VR_Records` | Where recordings are written. An absolute or network (`\\server\share`) path is used as is; a relative path is taken from the application folder. Shown in the **Recordings** section of App Configuration |
| `recordMinFreeSpaceGB` | `5` | Below this free space, recording is disabled automatically |
| `usb_switch_mode` | `stable` | What a RUNNING capture does when its headset gets cabled: `stable` (switch after the delay below, never while recording), `immediate`, or `next_start` (never interrupt, use USB at the next start). A capture on USB always falls back to WiFi when the cable is removed |
| `usb_switch_stable_sec` | `10` | How long the cable must stay connected before `stable` mode moves a capture to USB |
| `allow_control` | `false` | `false`: every capture starts with `--no-control`, so nothing (mouse, keyboard, clipboard) is sent to the headset and no cursor can appear in it. `true` only for tests that drive the headset from a capture window; it also brings back the models' `stay_awake` (scrcpy refuses `--stay-awake` without control) |
| `preferred_wifi_wait_sec` | `8` | A capture that would start over the non-preferred WiFi ADB mode (classic while TLS is preferred) waits up to this long (0-30 s) for the preferred one, so it is not moved, and its stream frozen again, a moment after it starts. `0` = never wait |
| `parameters.<Model>` | — | Per-model capture profiles (see below) |

Each supported model (`Quest 3`, `Quest 2`, `PICO 4 Ultra`) defines:

- `views` — named crop presets (`max`, `square`, `portrait`, `wide`, `fullscreen`), each with a per-eye `crop` rectangle (`width:height:x:y`) and de-tilting `angle`
- `max_size` — long-edge resolution cap in pixels (`0` = uncapped)
- `video_codec` / `video_encoder` — codec (h264) and optional specific Android encoder
- `video_buffer` — buffering in ms (jitter smoothing vs latency)
- `stay_awake` — keep the headset awake while captured (plugged in only; applied only when `scrcpy.allow_control` is `true`)
- `eye_merge` — *optional*, the **eye merge calibration** that enables the Merged (`M`) eye for this model. Its presence (and `enabled: true`) is what makes a model "supported". Written by the **Calibrate** / **Import JSON** buttons, not by hand:

  | Key | Meaning |
  |---|---|
  | `enabled` | `false` keeps the calibration but hides the Merged option |
  | `frame_width` / `frame_height` | Full side-by-side frame the calibration was measured on; a headset sending another size falls back to the right eye |
  | `relative_angle`, `shift_x`, `shift_y` | Rotation (degrees) and shift (pixels) between the two eye pictures |
  | `level_angle` | Rotation that levels the merged picture (half the relative angle) |
  | `base_eye` | `R` (default) or `L`: the main eye of views that do not choose their own (`merged.base_eye`) |
  | `feather_px` / `inset_px` | Width of the blend band at the base eye's lens edge, and its distance from the edge |
  | `lens_focal_px` / `ipd_m` | *Optional* lens model of the **merge depth**: fisheye focal of the merged picture (pixels per radian, 1150 on a Quest 3) and eye spacing in metres (default 0.063). Without `lens_focal_px` the merge depth is not offered. Kept by a recalibration |
  | `mask_left` / `mask_right` | Lens outlines, `"x,y x,y ..."` in eye pixels |
  | `canvas_width` / `canvas_height` | Size of the merged picture the view framings are drawn on |
  | `score`, `calibrated_at`, `calibrated_by`, `notes` | Information only |

  Any view may also carry `"transparent_corners": true` (checkbox in the visual editor, console scrcpy options `[8]`): for every eye (L, R or Merged) the area outside the lenses is shown **transparent** in the web video pages and OBS Browser Sources. It needs the model's lens outlines, i.e. an eye merge calibration (enabled or not). An RTSP/HLS player still shows those corners black - the video itself cannot carry transparency.

  Each view may then carry `"merged": { "crop": "w:h:x:y", "depth_m": 0.75, "base_eye": "L" }` — its framing of the merged picture, drawn on the **Merged** tab of the visual editor, and its **merge depth**. Without `crop`, the largest clean rectangle with the shape of the view's eye crop is used. `depth_m` (0.3 to 100 m, absent = far) is the distance at which the two eyes line up where they are blended: far suits scenery and rooms, a near value (menus, a table, objects held close) aligns close objects but doubles far ones in the blend band. `base_eye` is the view's main eye, which gives the centre of the picture (absent = the calibration's `base_eye`, R); the depth never moves it. Keep two views (e.g. `max` far and `max_near` at 0.75 m) to switch a headset between them.

The profile string assigned to each headset (`max-R-N-30-8`...) picks a view from here; format explained in [Streaming → capture profiles](streaming.md#scrcpy-capture-profiles).

### `Monitoring`

Alert thresholds used by the web UI and the OBS overlays:

| Key | Default |
|---|---|
| `headset_battery_warningLevel` / `criticalLevel` | 40 / 30 % |
| `controllers_battery_warningLevel` / `criticalLevel` | 30 / 15 % |
| `accessories_battery_warningLevel` / `criticalLevel` | 50 / 20 % (haptic accessories, see [Monitoring](web-interface.md#monitoring)) |
| `temperature_highLevel` | 50 °C |
| `temperature_warningLevel` | 42 °C |
| `cpu_temperature_warningLevel` / `cpu_temperature_highLevel` | 75 / 85 °C |
| `gpu_temperature_warningLevel` / `gpu_temperature_highLevel` | 75 / 85 °C |

CPU and GPU have their own bands because they run far hotter than the battery under load (a Quest 3 sits around 60-65 °C while streaming). Battery and skin temperatures use `temperature_*Level`. The bands colour the DIAG page tiles and the metric-history graphs.

### `Diag`

Settings of the headset DIAG page (see [Web interface](web-interface.md#headset-diag)):

| Key | Default | Description |
|---|---|---|
| `auto_refresh_sec` | `30` | How often the page re-reads its sections while auto-refresh is on |
| `cable_test_passes` | `3` | Push/pull passes run by the USB cable throughput test and the WiFi throughput test |
| `command_presets` | 4 presets | List of `{ "name", "command" }` shown in the ADB shell panel. Edited in `config.json` (the config page has no editor for it) |

### `Recordings`

Settings of the [Recordings page](web-interface.md#recordings). The record folder and the free-space floor themselves are `scrcpy.recordFolder` / `scrcpy.recordMinFreeSpaceGB` (see above); App Configuration shows all of them together in its **Recordings** section:

![Recordings section of App Configuration](pics/web_config_recordings.png)

| Key | Default | Description |
|---|---|---|
| `rescan_interval_min` | `10` | How often (minutes) the recordings database is reconciled with the record folder. It is also done at every start |
| `playback.max_height` | `720` | Maximum picture height of the browser preview (pixels) |
| `playback.fps` | `30` | Frame rate of the browser preview |
| `playback.bitrate_kbps` | `2000` | Bitrate of the browser preview (h264) |
| `playback.max_sessions` | `2` | Previews allowed at the same time - each one is a live encode on this PC |
| `playback.idle_timeout_sec` | `30` | A preview whose browser tab stopped responding is stopped after this delay |

The `playback` values only affect the browser preview; recording files are never re-encoded. Changes apply to the next preview started.

### `mediamtx`

| Key | Default | Description |
|---|---|---|
| `enabled` | `true` | Master switch for restreaming |
| `folder` | `MediaMTX\mediamtx_v...` | MediaMTX binary folder inside `sources\` |
| `rtsp_port` / `hls_port` / `webrtc_port` / `api_port` | 8554 / 8888 / 8889 / 9997 | Output ports |
| `stream_framerate` | `30` | Target fps when re-encoding |
| `stream_bitrate` | `6M` | Target bitrate when re-encoding |
| `reencode_in_ffmpeg` | `true` | `true` = re-encode to the values above (default), `false` = passthrough (`-c copy`) ([details](streaming.md#ffmpeg-re-encoding-and-streaming-options)) |
| `codec` | `h264` | Re-encoding codec: `h264` or `h265` |

### `VideoMonitor`

Browser-side behavior of the video wall: pause hidden streams after `pauseWhenHiddenDelay_sec` (default 10 s) to save bandwidth when the tab is not visible.

### `WebServer`

`enabled` (default `true`), `port` (default `8080`), and `openBrowserOnStartup` (default `true`) - automatically opens the default web browser to the dashboard when the app starts.

`sse` drives the live push channel the pages use to refresh as soon as something changes (instead of waiting for their polling timer):

| Key | Default | Description |
|---|---|---|
| `sse.enabled` | `true` | `false` makes every page fall back to plain polling — safe and reversible |
| `sse.poll_ms` | `250` | How often the server checks for changes (minimum 100) |
| `sse.max_clients` | `32` | Maximum open pages at once; more get polling only |
| `sse.heartbeat_sec` | `15` | Keep-alive interval |

Changing `sse` needs an application restart.

### `Network`

`waitForValidNetwork` (default `true`) - pauses startup if no network interface has a valid (non-APIPA) IP yet, re-checking every `checkIntervalSeconds` (default 5) until DHCP assigns one. Press any key during the wait to skip it and continue startup anyway.

### `MdnsResponder`

Optional mDNS responder so the web UI is reachable at `http://vrhm.local` instead of an IP. Disabled by default (mDNS resolution works from computers, but most mobile devices ignore it).

### `Battery`

`headset_charging_power_W` (default 13) — expected charger wattage, used to flag slow charging.

### `database`

The local SQLite database `data\vrhm.db` (headset registry, kiosks, live status, app catalogue, timers, metric history, recordings catalogue).

| Key | Default | Description |
|---|---|---|
| `metric_history_hours` | `24` | How long the [metric history](web-interface.md#metric-history) keeps its samples. Above 24, the graph page offers an *All records* window |
| `maintenance_interval_min` | `60` | How often old history is pruned |
| `backup.on_startup` / `backup.keep` | `true` / `5` | A copy of the database at every start, keeping the 5 most recent |
| `busy_timeout_ms`, `retry_max`, `integrity_check` | `5000`, `6`, `quick` | Internal tuning — leave as is |

### `Performance`

| Key | Default | Description |
|---|---|---|
| `GPU_Acceleration` | `true` | Use the GPU for video work |
| `GPU_Index` | `0` | Which GPU to use (see GPU list on the Monitoring page) |
| `Capture_Mode` | `StreamOnly` | Whether captures show a local window in addition to streaming |
| `Adaptive_Monitoring.enabled` | `true` | Slow down polling of unreachable headsets |

## WiFi credentials (not in config.json)

WiFi networks that VRHM can push to headsets (**Config → App Configuration → WiFi Networks**) are **not stored in `config.json`**. They are encrypted with Windows DPAPI in `data\wifi_networks.dat` — readable only by your Windows user on this machine, and never shipped in releases.

## Headset registry

The headset list (name, IP, serial, model, profile, per-headset switches) lives in the database `data\vrhm.db`, like the kiosks, timers, app catalogue and recordings catalogue. Manage it from the web UI ([Headset Settings](web-interface.md#headset-settings)) or the [console](console.md). Back up or move an installation by copying `config\config.json` and the whole `data\` folder while the application is closed.
