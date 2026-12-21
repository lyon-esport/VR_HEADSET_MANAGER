---
title: Manage a pool of Meta Quest and PICO headsets from one PC
description: >-
  VRHM is a Windows tool for VR arcades, XR events and VR showrooms: live view of
  every Meta Quest and PICO headset in a browser or OBS, battery and temperature
  monitoring, remote app launch, session timers, recordings and kiosk screens.
---

## Run a pool of VR headsets from one PC

**VR Headset Manager (VRHM)** lets the staff of a **VR arcade**, an **XR event** or a **VR showroom** see and control every **Meta Quest** and **PICO** headset of the floor from one Windows PC: what each player sees, live, plus battery, temperatures, running app and session time.

[Download the latest release](https://github.com/lyon-esport/VR_HEADSET_MANAGER/releases/latest) · [Installation](installation.md) · [Source code on GitHub](https://github.com/lyon-esport/VR_HEADSET_MANAGER) · [Contact](contact.md)

![VRHM Video Monitor: one live tile per headset with battery, controllers, temperature and session timer](pics/hero_video_monitor.jpg)

## What it does

- **Live screen mirroring of every headset** over WiFi or USB (ADB and scrcpy), shown on a video wall in any browser of the LAN, or as WebRTC / RTSP / HLS sources for **OBS**, VLC and streaming.
- **Monitoring**: headset and controller battery, charging power, CPU/GPU/skin temperatures, running app, with history graphs and OBS overlays.
- **Session timers** per headset, also driven by a REST API and an Elgato **Stream Deck** plugin.
- **Apps manager**: install, update, uninstall and launch apps on every headset remotely.
- **Kiosk screens**: push a headset feed, a wall of feeds or any web page to lobby TVs.
- **Recordings** of any headset, with preview, download and clean-up.
- **DIAG page** per headset: firmware, WiFi, USB cable test, recovery actions.
- **Runs locally**: no cloud account, no internet needed during the event, data stays on your PC.

## Who uses it

- **VR arcades and free-roam venues**: watch every player at a glance, spot a flat battery or a crashed game before the customer complains, show the action on lobby screens.
- **XR events, esport and LAN events**: broadcast headset views in OBS, run timed demo sessions, onboard dozens of headsets fast. VRHM was built for the Lyon e-Sport LAN.
- **VR showrooms, demo booths and trade fairs**: keep a pool of demo headsets charged, on the right app and mirrored to a big screen for the audience.

## VRHM and headset management platforms

Cloud device-management platforms such as ManageXR or ArborXR are built to enrol, configure and deploy content to headsets across sites. VRHM is built for the **live floor**: what every headset shows right now, its health, and the screens around it, from a PC on the local network. The two can be used together.

## Supported headsets

| Model | Status |
|---|---|
| Meta Quest 3 | Fully supported (per-eye crop, eye merge) |
| Meta Quest 2 | Fully supported |
| PICO 4 Ultra | Supported |
| Other Android-based headsets | Should work over WiFi ADB |

Requirements: a Windows 10/11 PC on the same network as the headsets, headsets in Developer Mode. About 4 CPU cores, 16 GB RAM and 2 GB of GPU memory handle ~4 headsets; the built-in [benchmark](streaming.md) tells you what your PC can take.

## FAQ

### How can I see what several Meta Quest headsets display, on one PC?
Install VRHM on a Windows PC of the same network, put the headsets in Developer Mode and add them once over USB. Each headset then appears as a live tile on the **Video Monitor** page, which any browser on the LAN can open. See [Getting started](getting-started.md).

### Can I show Quest headset views in OBS?
Yes. Every headset is restreamed as WebRTC (WHEP), RTSP and HLS through MediaMTX, so each one is a source in OBS. See [Streaming & OBS](streaming.md).

### Do the headsets need a cable?
No. After a one-time USB onboarding, VRHM works over WiFi and turns ADB over WiFi back on after reboots with a small companion app. It switches to USB on its own when a cable is plugged in. See [Connecting headsets](connecting-headsets.md).

### How many headsets can one PC handle?
It depends on the PC and the capture quality. The built-in benchmark measures it, and Video Quality Automation lowers the quality when the PC is overloaded. See [Video Quality Automation](vqa.md).

### Does it need an internet connection or an account?
No. Everything runs on your PC and your local network.

### Can a VR arcade or an event company use it?
Yes. VRHM is free to use under the [PolyForm Internal Use License 1.0.0](https://github.com/lyon-esport/VR_HEADSET_MANAGER/blob/main/LICENSE.md): any person or business may use it, and adapt it, for their own operations, including a commercial venue or event. Redistributing or selling the software is not allowed.

## Documentation

| Using VRHM | Reference |
|---|---|
| [Installation](installation.md) | [Configuration reference](configuration.md) |
| [Getting started](getting-started.md) | [Timer API](timer-api.md) |
| [Connecting headsets](connecting-headsets.md) | [VRHM ADB WiFi app](android-adb-wifi.md) |
| [Web interface tour](web-interface.md) | [Stream Deck plugin](streamdeck.md) |
| [Console](console.md) | [Contact](contact.md) |
| [Streaming & OBS](streaming.md) | [Power API](power-api.md) |
| [Recordings](recordings.md) | [Talk - technical](talk-technical.md) |
| [Applications manager](apps-manager.md) | |
| [Talk (voice)](talk.md) | |
| [Kiosk screens](kiosk-screens.md) | |
| [Video Quality Automation](vqa.md) | |
| [Troubleshooting & FAQ](troubleshooting.md) | |

VRHM is made by [Lyon e-Sport](https://github.com/lyon-esport) and builds on [scrcpy](https://github.com/Genymobile/scrcpy), [MediaMTX](https://github.com/bluenviron/mediamtx), [FFmpeg](https://ffmpeg.org/) and [SQLite](https://www.sqlite.org/).
