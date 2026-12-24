# Talk (voice to the headsets)

[← Back to documentation home](index.md) · Technical details: [Talk - technical](talk-technical.md)

![Talk page on a computer](pics/talk_desktop_call.jpg)

**Talk** lets an operator speak to the players in their headsets from any browser (PC, tablet, phone) and hear them answer. It is opened from the **Talk** button of the top bar (shown when Talk is enabled in the configuration).

![How a talk goes](pics/talk_flow.svg)

## On air, Call and Groups

![Talk page on a phone](pics/talk_phone_call.jpg)

- **On air** is your own switch: off, you leave your call, stop your talks and hear nobody. Other operators are not affected.
- **Call** is where you talk: pick a team on the left (or at the top on a phone), *All headsets* for everybody. Only connected headsets are listed.
- **Groups** is where teams are built.

## Teams (Groups view)

![Teams on a phone](pics/talk_phone_groups_light.jpg)

Drag headsets and operators between teams with the mouse or a finger. A headset is in one team at most. Each team has its own **Speaker** (your voice in the headsets) and **Mic** (how loud you hear the players) levels; *Own levels* gives one headset its own.

## Walkie-talkie or phone call

![Phone call mode, light theme](pics/talk_phone_light.jpg)

The switch in the header picks how you talk; each browser keeps its choice.

- **Walkie-talkie**: hold **Hold to talk** (or the Space key) to speak. While it is held you also hear the players. Your finger can slide off the button, the talk goes on until you let go.
- **Phone call**: **Join** a team. You are in the call **muted**: you hear the team. **Mute / unmute** to talk, **Leave** to hang up.
- Before Join you hear no player, except the one whose row button you hold.

## Talk to one headset (private talk)

![Headset rows with their talk buttons](pics/talk_private_row.jpg)

The round button of a headset row follows the call mode:

- **Walkie-talkie** (walkie icon): hold it. Only that headset hears you, and you hear it. When you let go you are back in your call.
- **Phone call** (phone icon): tap it to call that headset alone; the button turns red. Tap it again to hang up. **Mute me** also mutes this call. Calling another headset ends the first one, and so does a change of call mode.

Your call goes on for the other headsets meanwhile.

## Announce

![Join, then Announce](pics/talk_announce_rail.jpg)

Once joined, **Announce** speaks to the whole team: a start sound, your voice, then a roger beep. During an announcement:

- every other voice is silent on those headsets (other operators, the conference);
- the players' microphones are heard by nobody, so only your voice counts;
- everything comes back as it was when it ends.

## Conference

![Conference switch of a team](pics/talk_conference_row.jpg)

The **Conference** switch of a team lets its players hear each other, as in a group call. Operators who joined hear it too. An announcement pauses it.

## Video Monitor: Talk dock and talk buttons

![Talk dock in the Video Monitor](pics/talk_monitor_dock.jpg)

- The tab on the right edge of the Video Monitor opens the Talk page beside the videos (`|<` / `>|`).
- Each video tile can show a talk button for its headset. The **Talk buttons** toggle of the top bar shows or hides all of them (kept per browser). Off, no talk button is shown on any tile.
- Switching walkie-talkie / phone call keeps a running tile call: only your microphone follows the new mode.

## My settings

![My settings](pics/talk_phone_settings.jpg)

The gear opens your settings: operator name (the dice picks a random one), microphone and *Hold to test*, your levels, echo remover, auto gain, the hold-to-talk key, and **Emergency stop all** (stops every talk, call, announcement and conference of every operator).

## Settings that matter (configuration page, Push to talk)

![Talk settings on the configuration page](pics/talk_config_ptt.jpg)

| Setting | What it does |
|---|---|
| `PTT.enabled` | Talk on or off for the whole application. Off ends every communication. |
| `PTT.headset_speaker_pct` / `headset_mic_pct` | Default levels (Speaker / Mic). |
| `PTT.latch_mode` | Default mode of a new browser: walkie-talkie (false) or phone call (true). |
| `PTT.hotkey` | Hold-to-talk key (default Space). |
| `PTT.announce_sound` / `announce_end_sound` | Announcement start and end sounds. |
| `PTT.https_enabled` / `https_port` | HTTPS copy of the site, needed by the microphone of tablets and phones (port 8443). Stays on when Talk is off. |

## On a phone or a tablet

![First use on a phone](pics/talk_trust_phone.jpg)

The microphone only works on a secure page. From another device the Talk button opens `https://<server>:8443`. The first time, the device must trust the VRHM certificate: the page explains the one-time step (Android, iOS). On a Windows PC, the [Headset Toolbox](connecting-headsets.md#the-headset-toolbox-onboarding-from-another-pc) does it for you.

## Troubleshooting

![Talk page, light theme](pics/talk_desktop_light.jpg)

| Problem | What to do |
|---|---|
| No Talk button in the top bar | `PTT.enabled` is off, or the page was opened before it was turned on: reload. |
| "Microphone blocked" on a phone | Open the page over HTTPS (port 8443) and allow the microphone in the browser. |
| A headset does not hear you | Its row shows a warning sign: the VRHM Companion app is missing, old or not answering. Check it in Headsets settings. |
| Echo or howling | A headset near the PC hears the speakers. Turn on *Echo remover*, use a headset or lower the Mic level. |
| The Stream Deck key shows NO TALK PAGE | The key drives the Talk page of that PC: open the Talk page there. |
| A Listen stopped by itself | Nobody heard it for about a minute (page closed): VRHM stops it so the headset microphone does not stream for nothing. |
