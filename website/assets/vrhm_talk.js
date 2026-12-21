/*
 * vrhm_talk.js - Talk page (push to talk) of VR Headset Manager. See docs/talk-technical.md.
 *
 * - Operator voice: voice_client.js (microphone, WHIP publish, talk start / stop, loop protection). The
 *   microphone is open only while a talk button is held (or in a phone call), or while it is tested.
 * - Headset microphones: POST /api/voice/listen, then WHEP play of mic/<name>, mixed through one loop guard.
 * - Groups: blocks editor with Pointer Events drag and drop (mouse, touch, pen), persisted
 *   through /api/voice/groups*.
 * - Remote key: a Stream Deck key down / up (POST /api/voice/remote-ptt) makes this page talk, see the remote section.
 * - Texts: English defaults below, overridden by the Voice.Talk translation group served by
 *   GET /api/voice/config (texts).
 * Plain script, no dependency except voice_client.js and vrhm_common.js (VRHM.poll, VRHM.esc); live_events.js is used when present. ASCII only.
 */
(function () {
  'use strict';

  // ---- texts ---------------------------------------------------------------------------
  var EN = {
    PageTitle: 'Talk',
    NoMicTitle: 'The microphone is not available in this browser.',
    NoMicBody: 'Browsers only allow the microphone on an HTTPS page or on localhost, and this page was opened over plain HTTP. You can still control groups, listen to players and use the buttons, but no voice is sent.',
    DisabledTitle: 'Talk is disabled.',
    DisabledBody: 'Enable it in the application configuration (Talk section).',
    NoMediaMtxTitle: 'Streaming server not available.',
    NoMediaMtxBody: 'MediaMTX is disabled in the configuration, so voice cannot be sent or received.',
    OperatorLabel: 'Operator name',
    OperatorPath: 'Voice path',
    OperatorPlaceholder: 'Your name',
    OperatorDice: 'Another random name',
    PttSettings: 'PTT settings',
    OperatorInvalid: 'Enter a name (letters or digits).',
    OperatorNoLetters: 'This name has no usable letter or digit: the voice path will be "operator".',
    MicLabel: 'Microphone',
    MicTest: 'Hold to test',
    MicOff: 'Microphone off (opens when you talk)',
    MicConnecting: 'Connecting...',
    MicLive: 'Microphone on',
    MicReady: 'Ready on {0} headset(s) - nothing is sent until you press',
    MicRetry: 'Reconnecting (try {0})...',
    MicError: 'Microphone error',
    MicDenied: 'Microphone access was refused. Allow it in the browser address bar and try again.',
    MicNotFound: 'No microphone was found on this device.',
    MicFailed: 'The microphone could not be started: {0}',
    MicEnded: 'The microphone was disconnected.',
    NeedName: 'Enter your operator name first.',
    OptionsLabel: 'Options',
    CallModeLabel: 'Call mode',
    ModeWalkie: 'Walkie-talkie',
    ModeWalkieHint: 'Hold to talk',
    ModePhone: 'Phone call',
    ModePhoneHint: 'Click to open, both ways',
    HalfDuplexLabel: 'Mute Listen while an operator talks (only needed when you still hear an echo)',
    LoopWarn: 'Audio loop: your microphone hears the headset. Your voice is lowered to stop the squeal. Move the microphone away from the headset.',
    ListenLoop: 'Audio loop between your speakers and the headset: Listen is lowered. Turn the speakers down or use earphones.',
    OperatorInUse: 'Another device is using the name {0} now.',
    StopAll: 'STOP ALL',
    StopAllDone: 'Everything stopped.',
    StopAllPartial: 'Stopped, but some headsets did not answer.',
    StatusNobody: 'Nobody is talking.',
    StatusTalking: '{0} talks to {1}',
    StatusYouTalking: 'You are talking to {0}',
    StatusListening: 'Listening: {0}',
    StatusServerDown: 'Server unreachable',
    TargetAll: 'All headsets',
    ListenAll: 'Listen to ALL headsets',
    ListenGroup: 'Listen to {0}',
    ListenTargetOn: 'Stop listening ({0})',
    ListenNobody: 'No headset to listen to: {0}',
    ListenSkipped: 'Not listening to: {0}',
    ListenSkipOff: 'Talk off',
    ListenSkipOffline: 'offline',
    OperatorsTitle: 'Operators',
    OperatorDrag: 'Drag it to the global section or to a group (or press Left / Right)',
    OperatorsNone: 'No operator here: drag one.',
    GlobalTitle: 'Global',
    ScopeEveryone: 'Everyone',
    ScopeYou: 'you',
    ScopeChanged: 'You now talk to and hear: {0}',
    PttAll: 'Talk to ALL headsets',
    PttAllOn: 'TALKING to ALL headsets',
    PttGroup: 'Talk to {0}',
    PttGroupOn: 'TALKING to {0}',
    PttHeadset: 'Talk',
    PttButtonHold: 'Hold to talk to this headset',
    PttButtonCall: 'Call this headset: you hear each other until you hang up',
    PttButtonHangUp: 'End the call',
    PttCall: 'Call',
    PttCallTo: 'Call {0}',
    PttCallAll: 'Call ALL headsets',
    PttCalling: 'Calling...',
    PttHangUp: 'Hang up',
    CallEnded: 'The call was ended.',
    JoinCall: 'Join call',
    InCallWith: 'In call: {0}',
    InCallWithTip: 'This headset is in your call with {0}. Press to leave that call.',
    LeaveCall: 'Leave call',
    JoinCallTip: 'Talk to this headset only and hear it at once.',
    JoinGroup: 'Join {0}',
    LeaveGroup: 'Leave {0}',
    JoinAll: 'Join all',
    LeaveAll: 'Leave all',
    JoinConference: 'Join the conference',
    LeaveConference: 'Leave the conference',
    JoinTip: 'Hear the players at once. Phone call: your microphone is open unless muted. Walkie-talkie: hold to talk.',
    JoinPlace: 'Join {0}',
    LeavePlace: 'Leave {0}',
    Mute: 'Mute',
    Muted: 'Muted',
    MuteTip: 'Muted: you only listen. Tap again to talk.',
    LevelsTitle: 'Headset voice levels',
    LevelSpeaker: 'Headset speaker',
    LevelMic: 'Headset mic',
    LevelSpeakerTip: 'How loud your voice plays in the headsets: never quieter than this share of the headset volume, even when the player turned the sound down.',
    LevelMicTip: 'How loud you hear the players (100 % = as received).',
    LevelsCustom: 'Customize per headset',
    LevelsCustomOn: 'Hide per headset levels',
    LevelReset: 'Same as all',
    LevelResetTip: 'This headset follows the global levels again.',
    LevelOwn: 'Own levels',
    LevelFailed: 'The level was not saved: {0}',
    HoldToTalk: 'Hold to talk',
    HoldTalking: 'Talking...',
    HoldToTalkTip: 'Your microphone is open while held. You keep hearing the players.',
    ConfStart: 'Start conference',
    ConfStop: 'Stop conference',
    ConferenceOffText: 'Conference off',
    JoinedNoConference: 'players do not hear each other',
    JoinedYou: 'You are in',
    ConfStoppedLeft: 'The conference was stopped: you left it.',
    PttHeadsetOn: 'TALKING',
    PttEmptyGroup: 'This group has no headset.',
    GroupsTitle: 'Teams',
    NewGroup: '+ Team',
    NewGroupName: 'Team {0}',
    PoolTitle: 'Unassigned',
    PoolEmpty: 'Every headset is in a group.',
    BlockEmpty: 'Drop headsets here.',
    NoHeadsets: 'No headset is registered yet.',
    Rename: 'Click to rename',
    Recolor: 'Group colour',
    DeleteGroup: 'Delete team',
    ConfirmDelete: 'Delete the team "{0}"? The headsets stay registered.',
    GripTitle: 'Drag to move it to another team (a headset is in one team only). Drop on Unassigned to take it out of its team.',
    TileMenu: 'Groups of this headset',
    TileMenuTitle: 'Team',
    Listen: 'Listen',
    ListenStarting: 'Starting...',
    ListenOn: 'Listening',
    ListenRemote: 'Hear here',
    ListenTap: 'Tap to play',
    ListenFailed: 'Could not listen to {0}: {1}',
    ListenLost: 'The audio of {0} stopped.',
    ListenInConference: 'In a conference: you hear this headset there.',
    Conference: 'Conference',
    ConferenceTip: 'Everybody here hears each other, hands-free. The microphone of a headset is sent while its player speaks.',
    ConferenceStarting: 'Starting...',
    ConferenceIn: '{0} of {1} headsets in',
    ConferenceEmpty: 'No headset here.',
    ConferenceNoOnline: 'On - waiting for a headset to come online.',
    ConferenceTalking: 'Speaking: {0}',
    ConferenceWaiting: 'Waits: the global conference is on.',
    ConferencePaused: 'Paused by an announcement',
    ScopeBanner: 'You are in {0}: only the headsets of {0} are shown.',
    ScopeBackGlobal: 'Back to Global',
    ShowOfflineLabel: 'Show offline headsets',
    HeadsetOfflineTitle: 'Offline: the headset is not connected',
    AnnounceSound: 'Announcement sound... talk after it',
    ConferenceHear: 'Hear it',
    ConferenceHearing: 'Hearing',
    ConferenceOffline: 'does not answer',
    ConferenceOld: 'VRHM app too old (1.8.0 needed)',
    ConferenceOffState: 'Talk off',
    ConferenceJoining: 'joining',
    ConferenceError: 'microphone muted on the headset',
    Announce: 'ANNOUNCE',
    AnnounceOn: 'ANNOUNCING',
    AnnounceHorn: 'Chime...',
    AnnounceTip: 'Only you are heard: conferences and the other operators are silent until you release.',
    AnnounceBanner: 'ANNOUNCEMENT - {0} to {1}. Conferences and other operators are silent.',
    MicPathApp: 'Sound sent by the VRHM app of the headset',
    MicPathScrcpy: 'Sound captured by scrcpy (longer delay)',
    TalkFailed: 'Talk failed: {0}',
    TalkPartial: 'Not reached: {0}',
    Disabled: 'Talk is disabled in the configuration.',
    ServerError: 'Server error.',
    Saved: 'Saved.',
    ErrGeneric: 'The request failed.',
    Help: 'Choose a team, then Join to hear its players at once. Phone call mode: your microphone stays open while you are in; Mute me to only listen. Walkie-talkie mode: hold Hold to talk (or the {0} key) to talk. Start conference lets the players of the team hear each other. Announce (once joined): the players hear only you. In Groups, drag a headset or an operator to another team (a headset is in one team only); drop a headset on Unassigned to take it out of its team.',
    RemoteReleased: 'Remote talk released automatically (no key release received).',
    RemoteDuplicate: 'Another Talk page uses this operator name. Only the oldest one answers the Stream Deck: use one page per operator name.',
    OnlineYes: 'online',
    OnlineNo: 'offline',
    MicDeviceLabel: 'Microphone device',
    MicDeviceDefault: 'Default microphone',
    MicLevel: 'Microphone level',
    OnAir: 'ON AIR',
    MicSilentWarn: 'No sound from your microphone: check that it is not muted and that the right device is selected.',
    HeardYes: 'Hears you',
    HeardSilent: 'Receives silence',
    HeardWaiting: 'Waiting for audio',
    HeardNo: 'Not receiving',
    HeardNoVoice: 'Companion too old',
    HeardSummary: '{0}/{1} headsets hear you',
    HeardReduced: 'Near you: {0} dB',
    HeardReducedTip: 'This headset is close to you. It plays your voice more quietly to prevent a sound loop.',
    ListenNear: 'Near you: quiet',
    ListenNearTap: 'Press once for full volume, once more to stop.',
    ListenNearTip: 'This headset hears the PC speakers: it is next to you. Its sound is turned down here so you do not hear everything twice.',
    PttOff: 'Talk off',
    PttOffTitle: 'Talk is off on this headset. Open its menu to turn it on.',
    PttOffGroup: 'Talk is off on every headset of this group.',
    PttSwitch: 'Talk on this headset',
    PttSwitchLater: 'Saved. The headset gets it when it answers.',
    OnAirSwitch: 'On air',
    OnAirTip: 'Turn off to leave your call and stop your talk and listens on this page (other operators go on)',
    OffAirDone: 'Off air: your call, talk and listens on this page stopped.',
    PartOff: 'Off air: turn On air back on to talk.',
    MySettings: 'My settings',
    SettingsClose: 'Close',
    TabCall: 'Call',
    TabGroups: 'Groups',
    TeamsTitle: 'Teams',
    AllTeam: 'All headsets',
    HeadsetsConnected: 'Headsets (connected only)',
    NoHeadsetOnline: 'No headset of this team is connected.',
    NConnected: '{0} connected',
    ConfNone: 'No conference running',
    ConfRunning: 'Conference running',
    InCall: 'In call {0}',
    ConfOnText: 'Conference on: players hear each other',
    Join: 'Join',
    Leave: 'Leave',
    JoinHint: 'Join to talk and announce',
    AnnounceTo: 'to {0}\n{1} connected',
    MuteMe: 'Mute me',
    UnmuteMe: 'Unmute me',
    HotkeyHint: 'key: {0}',
    MuteHeadset: 'Mute this headset for me',
    UnmuteHeadset: 'Hear this headset again',
    MuteHeadsetConf: 'In a conference: muting one headset needs a Companion update',
    HeadsetMutedTag: 'muted',
    InCallTag: 'in call',
    CallHeadset: 'Call {0} alone',
    HangUpHeadset: 'Hang up {0}',
    HoldHeadset: 'Hold to talk to {0}',
    AnnouncingTitle: '{0} is announcing',
    AnnouncingSub: 'to {0} - {1}',
    AnnounceOverlayBody: 'Everything else is silent until the announcement ends. You can still use STOP ALL in the settings.',
    MyLevels: 'My levels',
    MyVoiceLevel: 'My voice in headsets',
    HearLevel: 'I hear players at',
    SoundProcessing: 'Sound processing',
    EchoRemover: 'Echo remover',
    AutoGain: 'Auto gain (players)',
    HotkeyLabel: 'Hold-to-talk key',
    SetKey: 'Set key',
    SetKeyWait: 'Press a key...',
    AdminSettings: 'Server talk settings (admin)',
    EmergencyStop: 'Emergency stop all',
    StopConfirmTitle: 'Stop all communications?',
    StopConfirmBody: 'Every call, conference, announcement and listen stops, for every operator.',
    StopConfirmCheck: 'I understand',
    Cancel: 'Cancel',
    StopAllBtn: 'Stop all',
    TeamLevels: 'Team levels',
    TeamMenu: 'Team menu',
    CustomColor: 'Custom colour',
    ColorHue: 'Colour',
    ColorLight: 'Light',
    ColorSet: 'Set',
    ChangeColor: 'Change colour',
    RenameTeam: 'Rename',
    NoOperator: 'no operator',
    LevelSpeakerShort: 'Speaker',
    LevelMicShort: 'Mic'
  };
  var texts = {};
  function t(key) {
    var s = (texts && texts[key]) || EN[key] || key;
    for (var i = 1; i < arguments.length; i++) s = s.split('{' + (i - 1) + '}').join(String(arguments[i]));
    return s;
  }

  // ---- small helpers --------------------------------------------------------------------
  function $(id) { return document.getElementById(id); }
  function esc(s) { return window.VRHM ? window.VRHM.esc(s) : String(s == null ? '' : s).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function toDisplayName(n) { return String(n == null ? '' : n).replace(/ /g, '_'); }
  var VC = window.VoiceClient, api = VC.api, operatorPath = VC.operatorPath, targetKey = VC.targetKey, lsGet = VC.lsGet, lsSet = VC.lsSet;

  var toastTimer = 0;
  function toast(msg, isErr) {
    var el = $('toast');
    el.textContent = msg;
    el.className = 'toast' + (isErr ? ' error' : '');
    el.hidden = false;
    clearTimeout(toastTimer);
    toastTimer = setTimeout(function () { el.hidden = true; }, isErr ? 6000 : 3000);
  }

  function nameHasUsableChar(name) {
    var s = String(name || '');
    try { s = s.normalize('NFD').replace(/[\u0300-\u036f]/g, ''); } catch (e) {}
    return /[a-z0-9]/i.test(s);
  }

  // ---- state ----------------------------------------------------------------------------
  var cfg = { settings: {}, webrtcPort: 0, whipBaseUrl: '', whepBaseUrl: '', mediamtxEnabled: true };
  var opName = '';
  var headsets = [];            // [{id, name}]
  var groups = [];              // [{id, name, color, sortOrder, headsetIds:[]}]
  var online = {};              // display name (underscored) -> true
  var onlineKnown = false;      // the first /api/headsets-status answer arrived
  var talkIssue = {};           // display name -> why talk cannot work on this online headset
  var serverState = { operators: [], listens: [], conferences: [], enabled: true, off: {}, levels: null };
  var confSeen = false;      // first state read done: a conference already on then is not a "start"
  var netError = false;
  var selected = { type: 'all', id: 0 };   // last selected target (the hotkey talks to it)
  var talk = null;              // the talk of this page (voice.talk): {key, target, source}
  function phone() { return window.CallMode.get() === 'phone'; }
  function onCall() { return !!(talk && talk.source === 'call'); }
  var holdPointer = false;      // a pointer is held on a talk button: no DOM rebuild
  var pendingRender = false;
  var editingGroup = 0;
  var openMenu = null;
  var mutChain = Promise.resolve();

  var palette = ['#3b82f6', '#22c55e', '#f59e0b', '#ef4444', '#a855f7', '#14b8a6', '#ec4899', '#84cc16'];

  // ---- page layout state: the view (Call / Groups), the team shown in the Call view, On air -----------------
  var ALL_COLOR = '#475569';
  var view = lsGet('vrhm-talk-view') === 'groups' ? 'groups' : 'call';
  var team = (function () { var v = lsGet('vrhm-talk-team') || 'all'; return /^\d+$/.test(v) ? { type: 'group', id: parseInt(v, 10) } : { type: 'all', id: 0 }; })();
  var wasDisabled = false;
  var participating = true;      // On air switch: off after a Stop all, until the operator turns it back on
  var hmuted = {};               // headset id -> true: this operator does not hear that headset (local only)
  var ownOpen = {};              // headset id -> true: its "Own levels" sliders are shown in the Groups view
  var dock = /[?&]dock(=1)?(&|$)/.test(location.search);
  function teamValid() { return team.type === 'all' || !!groupById(team.id); }
  function teamTarget() {
    if (scopeId) return { type: 'group', id: scopeId };
    return teamValid() ? { type: team.type, id: team.id || 0 } : { type: 'all', id: 0 };
  }
  function setTeam(tg) {
    team = { type: tg.type, id: tg.id || 0 };
    lsSet('vrhm-talk-team', team.type === 'all' ? 'all' : String(team.id));
    selectTarget(teamTarget());
    renderCall(true);
  }
  function teamColor(tg) { var g = tg.type === 'group' ? groupById(tg.id) : null; return g ? g.color : ALL_COLOR; }
  // White text on a dark colour, black on a light one.
  function textOn(hex) {
    var m = /^#?([0-9a-f]{6})$/i.exec(String(hex || '')); if (!m) return '#fff';
    var n = parseInt(m[1], 16), r = (n >> 16) & 255, g = (n >> 8) & 255, b = n & 255;
    return (0.299 * r + 0.587 * g + 0.114 * b) > 160 ? '#111' : '#fff';
  }
  // the label of the key follows the keyboard layout once the browser knows it (hotkey.js)
  window.VRHMHotkey.onLayout(function () { setText($('hk-label'), window.VRHMHotkey.label(hotkeyValue())); if (typeof updateDynamic === 'function') updateDynamic(); });
  function hotkeyValue() { return lsGet('vrhm-talk-hotkey') || (cfg.settings && cfg.settings.hotkey) || 'Space'; }
  function onlineIds(ids) { return ids.filter(function (id) { return !headsetOffline(id); }); }

  function groupById(id) { for (var i = 0; i < groups.length; i++) if (groups[i].id === id) return groups[i]; return null; }
  function headsetById(id) { for (var i = 0; i < headsets.length; i++) if (headsets[i].id === id) return headsets[i]; return null; }
  function targetLabel(tg) {
    if (tg.type === 'all') return t('TargetAll');
    if (tg.type === 'group') { var g = groupById(tg.id); return g ? g.name : ('#' + tg.id); }
    var h = headsetById(tg.id); return h ? h.name : ('#' + tg.id);
  }

  // ---- operator voice (voice_client.js) ---------------------------------------------------------
  var voice = VC.create({
    t: t, toast: toast, cfg: function () { return cfg; }, operator: function () { return opName; },
    onTalk: function () { talk = voice.talk; joinTalkChanged(); applyHalfDuplex(); renderMic(); updateDynamic(); },
    isOffline: function (hid) { return headsetOffline(parseInt(hid, 10)); },
    onAbort: function () { if (pendingRender) { pendingRender = false; renderAll(); } },
    onConn: function () { if (voice.mic.stream && !micListed) { micListed = true; fillMicDevices(); } renderMic(); },
    onLevel: function (level, silent) { renderMicMeter(level); $('mic-silent').hidden = !(silent && talk); },
    onDelivery: renderDelivery,
    onGuard: function (s) { $('mic-loop').hidden = !(s.active && talk); if (s.active && talk) listenLoopHeard(); }
  });
  var micListed = false;

  function renderMic() {
    var pill = $('mic-pill'), txt = $('mic-pill-text'), conn = voice.conn, mic = voice.mic;
    var cls = 'pill', label = t('MicOff');
    if (mic.error) { cls += ' bad'; label = t('MicError'); }
    else if (conn.status === 'retry') { cls += ' wait'; label = t('MicRetry', conn.retryN); }
    else if (mic.stream && !talk && !mic.testing && voice.readyIds.length) { cls += ' ready'; label = t('MicReady', voice.readyOn.length); }
    else if (mic.stream) { cls += ' live'; label = t('MicLive'); }
    else if (talk && conn.status !== 'live') { cls += ' wait'; label = t('MicConnecting'); }
    else if (conn.status === 'error') { cls += ' bad'; label = t('MicError'); }
    pill.className = cls;
    if (txt.textContent !== label) txt.textContent = label;
    pill.title = mic.error || conn.error || '';
    $('btn-mic').disabled = !VC.micAvailable();
    $('onair').classList.toggle('on', voice.onAir());
    if (!talk) $('mic-loop').hidden = true;
  }
  function renderMicMeter(level) {
    $('mic-meter').style.width = Math.round(level * 100) + '%';
    var wrap = $('mic-meter-wrap');
    wrap.setAttribute('aria-valuenow', String(Math.round(level * 100)));
    wrap.classList.toggle('dim', !talk);
  }

  // Lists the audio inputs (labels appear once the microphone was allowed) and keeps the saved choice.
  function fillMicDevices() {
    var sel = $('mic-device');
    if (!navigator.mediaDevices || !navigator.mediaDevices.enumerateDevices) { sel.hidden = true; return; }
    navigator.mediaDevices.enumerateDevices().then(function (list) {
      var saved = lsGet('vrhm-talk-micdevice') || '';
      var html = '<option value="">' + esc(t('MicDeviceDefault')) + '</option>';
      var n = 0;
      list.forEach(function (d) {
        if (d.kind !== 'audioinput' || !d.deviceId || d.deviceId === 'default' || d.deviceId === 'communications') return;
        n++;
        html += '<option value="' + esc(d.deviceId) + '">' + esc(d.label || (t('MicDeviceLabel') + ' ' + n)) + '</option>';
      });
      sel.innerHTML = html;
      sel.value = saved && list.some(function (d) { return d.deviceId === saved; }) ? saved : '';
    }).catch(function () {});
  }
  // The next talk opens the new device; a running one ends.
  function onMicDeviceChange() {
    lsSet('vrhm-talk-micdevice', $('mic-device').value || '');
    stopTalk();
  }
  function bindMicTest() {
    var btn = $('btn-mic');
    var set = function (on) { btn.classList.toggle('on', on); voice.testMic(on); };
    btn.addEventListener('pointerdown', function (e) { if (e.button > 0) return; try { btn.setPointerCapture(e.pointerId); } catch (x) {} set(true); });
    ['pointerup', 'pointercancel', 'lostpointercapture', 'blur'].forEach(function (ev) { btn.addEventListener(ev, function () { if (voice.mic.testing) set(false); }); });
    btn.addEventListener('keydown', function (e) { if (e.key !== 'Enter' && e.key !== ' ') return; e.preventDefault(); e.stopPropagation(); if (!e.repeat) set(true); });
    btn.addEventListener('keyup', function (e) { if (e.key !== 'Enter' && e.key !== ' ') return; e.preventDefault(); e.stopPropagation(); set(false); });
  }

  // ---- delivery feedback: which target headsets really hear the operator -----------------------
  function renderDelivery() {
    var els = document.querySelectorAll('[data-heard]');
    for (var i = 0; i < els.length; i++) {
      var h = voice.delivery.byId[parseInt(els[i].getAttribute('data-heard'), 10)];
      if (!h) { if (!els[i].hidden) els[i].hidden = true; continue; }
      var info = VC.heardInfo(h.status, t);
      var near = h.status === 'heard' && h.reductionDb < 0;
      if (near) info = { cls: 'near', txt: t('HeardReduced', h.reductionDb) };
      var cls = 'heard ' + info.cls;
      if (els[i].className !== cls) els[i].className = cls;
      if (els[i].textContent !== info.txt) els[i].textContent = info.txt;
      els[i].title = near ? t('HeardReducedTip') : h.error || (h.levelDb != null ? (h.levelDb + ' dBFS') : '');
      els[i].hidden = false;
    }
    var sum = $('heard-sum');
    if (!sum) return;
    var s = voice.delivery.summary;
    if (!s || !s.total) { sum.textContent = ''; sum.className = 'heard-sum'; return; }
    sum.textContent = t('HeardSummary', s.heard, s.total);
    sum.className = 'heard-sum ' + (s.heard === s.total ? 'ok' : (s.heard ? '' : 'bad'));
  }

  // ---- talk (PTT) -----------------------------------------------------------------------------
  // Reason why a target cannot be talked to (push to talk switched off on its headsets), else ''.
  function targetOff(tg) {
    if (tg.type === 'headset') return serverState.off[tg.id] ? t('PttOffTitle') : headsetOffline(tg.id) ? t('HeadsetOfflineTitle') : '';
    var g = tg.type === 'group' ? groupById(tg.id) : null;
    return (g && g.headsetIds.length && g.headsetIds.every(function (id) { return serverState.off[id]; })) ? t('PttOffGroup') : '';
  }
  // A headset ADB does not reach (red / grey dot). Unknown until the first status read: then nothing is offline.
  function headsetOffline(hid) { var h = headsetById(hid); return !!(onlineKnown && h && !online[toDisplayName(h.name)]); }
  function setHeadsetPtt(hid, on) {
    if (on) delete serverState.off[hid]; else serverState.off[hid] = true;
    updateDynamic();
    api('POST', '/api/voice/enabled', { headsetId: hid, enabled: on }, 10000).then(function (r) {
      if (reportApi(r)) { if (r.data.applied) toast(t('Saved')); else toast(t('PttSwitchLater') + (r.data.error ? ' ' + r.data.error : ''), true); }
      return pollState();
    }).catch(function () { toast(t('ErrGeneric'), true); });
  }

  // v3: off by default, the echo of the operator is cancelled in each Listen instead.
  var HALF_DUPLEX_KEY = 'vrhm-talk-halfduplex-v3';

  // Audio loop guard. Operator voice -> headset speaker -> headset microphone -> Listen -> PC speakers
  // -> operator microphone howls. Each Listen goes through an echo canceller that knows what this page sends
  // (listenConnect), so Listen stays on. It is silent while an operator talks, and until the end of the voice
  // has come back through the Listen delay, when the option is on, where no canceller can run (plain HTTP
  // page), and for the rest of a talk in which a loop was heard all the same. That covers every Listen for
  // this page's own talk, and the headsets talked to for the talk of another operator.
  var LISTEN_TAIL_MS = 1200, OTHER_TALK_HOLD_MS = 2000;   // the state of the others is read once a second
  var duplex = { talking: false, endedAt: 0, others: {}, loop: false };
  function listenLoopHeard() { if (talk && !duplex.loop) { duplex.loop = true; applyHalfDuplex(); } }
  function listenMuted(hid) {
    var now = Date.now(), l = listens[hid];
    if (onCall() && !talk.target.announce) return false;      // a call goes both ways; the loop guards only lower
    if (!$('chk-halfduplex').checked) return !!(duplex.loop || (l && !l.echo)) && (!!talk || now - duplex.endedAt < LISTEN_TAIL_MS);
    return !!talk || now - duplex.endedAt < LISTEN_TAIL_MS || now < (duplex.others[hid] || 0);
  }
  function applyHalfDuplex() {
    if (talk) duplex.talking = true;
    else if (duplex.talking) {
      duplex.talking = false; duplex.endedAt = Date.now();
      setTimeout(function () { if (!talk) duplex.loop = false; applyHalfDuplex(); }, LISTEN_TAIL_MS + 20);
    }
    Object.keys(listens).forEach(function (k) { var l = listens[k]; listenSetMute(k, l); });
  }
  function noteOtherTalks() {
    remoteOps().forEach(function (o) { (o.headsetIds || []).forEach(function (id) { duplex.others[id] = Date.now() + OTHER_TALK_HOLD_MS; }); });
    applyHalfDuplex();
  }

  // The sound of a Listen goes through the mixed output (listenBus); its own <audio> then stays muted.
  function listenSetMute(hid, l) {
    // hushed: the headset is under an announcement (of any operator): its player is not heard until it ends.
    var m = listenMuted(hid) || !!hmuted[hid] || VC.hushed(hid), lv = levelOf(Number(hid), 'mic') / 100;
    l.micLevel = lv;
    if (l.gain) l.gain.gain.value = m ? 0 : (l.nearPc ? NEAR_PC_GAIN : 1) * lv;
    if (l.audio) { l.audio.muted = l.viaBus || m; try { l.audio.volume = Math.min(1, lv); } catch (e) {} }
  }

  // ---- voice levels of the headsets (GET/POST /api/voice/levels, also in every state poll) -----------------------
  // speaker = how loud the operator voice plays in a headset (0-100 %), mic = how loud the player is heard here
  // (0-200 %). A headset value wins, then the value of its team, then the global pair ("My levels" in the settings).
  var LEVEL_MAX = { speaker: 100, mic: 200 }, LEVEL_STEP = { speaker: 5, mic: 10 };
  var levelEdit = null, levelSent = {};
  function levelsKeep(l) { return (levelEdit && serverState.levels) ? serverState.levels : (l || serverState.levels); }   // never under a moving slider
  function levelFind(list, id) { for (var i = 0; i < (list || []).length; i++) if (list[i].id === id) return list[i]; return null; }
  function levelOwn(id) { var l = serverState.levels; return l ? levelFind(l.headsets, id) : null; }
  function levelGroup(gid) { var l = serverState.levels; return l ? levelFind(l.groups, gid) : null; }
  function groupOfHeadset(id) { for (var i = 0; i < groups.length; i++) if (groups[i].headsetIds.indexOf(id) >= 0) return groups[i].id; return 0; }
  function levelGlobal(kind) { var l = serverState.levels; return (l && l[kind] != null) ? l[kind] : (kind === 'mic' ? 100 : 50); }
  function levelOfGroup(gid, kind) { var g = gid ? levelGroup(gid) : null; return (g && g[kind] != null) ? g[kind] : levelGlobal(kind); }
  function levelOf(id, kind) {
    var own = id ? levelOwn(id) : null;
    if (own && own[kind] != null) return own[kind];
    return levelOfGroup(id ? groupOfHeadset(id) : 0, kind);
  }
  // One slider: id = headset (0 = none), gid = team (0 = none); both 0 = the global value.
  function levelSlider(kind, id, gid, label) {
    var v = id ? levelOf(id, kind) : levelOfGroup(gid, kind);
    var own = id ? !!(levelOwn(id) && levelOwn(id)[kind] != null) : gid ? !!(levelGroup(gid) && levelGroup(gid)[kind] != null) : false;
    return '<label class="lv' + (own ? ' own' : '') + '" title="' + esc(t(kind === 'speaker' ? 'LevelSpeakerTip' : 'LevelMicTip')) + '"><span>' + esc(label || t(kind === 'speaker' ? 'LevelSpeakerShort' : 'LevelMicShort')) + '</span>' +
      '<input type="range" min="0" max="' + LEVEL_MAX[kind] + '" step="' + LEVEL_STEP[kind] + '" value="' + v + '" data-level="' + kind + '" data-lhid="' + (id || 0) + '" data-lgid="' + (gid || 0) + '" aria-label="' + esc(t(kind === 'speaker' ? 'LevelSpeaker' : 'LevelMic')) + '">' +
      '<output>' + v + ' %</output></label>';
  }
  function renderLevels() {
    var g = $('levels-global');
    if (g && !(levelEdit && g.contains(levelEdit))) {
      var sig = ['g', levelGlobal('speaker'), levelGlobal('mic')].join('|');
      if (g.getAttribute('data-sig') !== sig) { g.innerHTML = levelSlider('speaker', 0, 0, t('MyVoiceLevel')) + levelSlider('mic', 0, 0, t('HearLevel')); g.setAttribute('data-sig', sig); }
    }
    var gls = document.querySelectorAll('[data-glevels]');
    for (var gi = 0; gi < gls.length; gi++) {
      var gid = parseInt(gls[gi].getAttribute('data-glevels'), 10);
      if (levelEdit && gls[gi].contains(levelEdit)) continue;
      var gsig = [levelOfGroup(gid, 'speaker'), levelOfGroup(gid, 'mic'), !!levelGroup(gid)].join('|');
      if (gls[gi].getAttribute('data-sig') === gsig) continue;
      gls[gi].innerHTML = levelSlider('speaker', 0, gid) + levelSlider('mic', 0, gid);
      gls[gi].setAttribute('data-sig', gsig);
    }
    var tiles = document.querySelectorAll('.tile[data-hid]');
    for (var i = 0; i < tiles.length; i++) {
      var tile = tiles[i], id = parseInt(tile.getAttribute('data-hid'), 10), box = tile.querySelector('[data-tlevels]'), sw = tile.querySelector('[data-own]');
      var own = levelOwn(id), open = !!(own || ownOpen[id]);
      if (sw && sw.checked !== open) sw.checked = open;
      if (!box) continue;
      box.hidden = !open;
      if (!open || (levelEdit && box.contains(levelEdit))) continue;
      var sig2 = [levelOf(id, 'speaker'), levelOf(id, 'mic'), !!own, own && own.speaker, own && own.mic].join('|');
      if (box.getAttribute('data-sig') === sig2) continue;
      box.innerHTML = levelSlider('speaker', id, 0) + levelSlider('mic', id, 0);
      box.setAttribute('data-sig', sig2);
    }
    Object.keys(listens).forEach(function (k) { var l = listens[k]; if (l.micLevel !== levelOf(Number(k), 'mic') / 100) listenSetMute(k, l); });
  }
  function levelPost(body) {
    return VC.api('POST', '/api/voice/levels', body, 8000).then(function (r) {
      if (r.data && r.data.speaker != null) serverState.levels = r.data;
      if (!r.ok || !(r.data && r.data.ok)) toast(t('LevelFailed', (r.data && r.data.error) || t('ErrGeneric')), true);
      renderLevels();
    }).catch(function () { toast(t('LevelFailed', t('ErrGeneric')), true); });
  }
  function levelSend(input, now) {
    var kind = input.getAttribute('data-level'), id = parseInt(input.getAttribute('data-lhid'), 10) || 0, gid = parseInt(input.getAttribute('data-lgid'), 10) || 0, key = kind + ':' + id + ':' + gid;
    var out = input.parentNode.querySelector('output');
    if (out) out.textContent = input.value + ' %';
    clearTimeout(levelSent[key]);
    levelSent[key] = setTimeout(function () { levelPost({ headsetId: id, groupId: gid, kind: kind, value: parseInt(input.value, 10) || 0 }); }, now ? 0 : 300);
  }
  document.addEventListener('input', function (e) { var el = e.target; if (el.matches && el.matches('input[data-level]')) { levelEdit = el; levelSend(el, false); } });
  document.addEventListener('change', function (e) { var el = e.target; if (el.matches && el.matches('input[data-level]')) { levelSend(el, true); setTimeout(function () { if (levelEdit === el) levelEdit = null; }, 1500); } });

  function selectTarget(tg) { if (tg.announce) return; selected = { type: tg.type, id: tg.id || 0 }; updateDynamic(); }

  function startTalk(target, source) {
    if (talk && talk.key === targetKey(target)) return;
    if (!participating) { toast(t('PartOff'), true); return; }   // On air is off
    var offWhy = targetOff(target);
    if (offWhy) { toast(offWhy, true); return; }
    selectTarget(target);
    if (target.announce) { announceWithSound(target, source); return; }
    voice.start(target, source);
  }
  function stopTalk() { if (annPending) { annPending = null; updateDynamic(); } voice.stop(); }

  // An Announce first plays the announcement sound (default the station chime) in the headsets and on this page (POST
  // /api/voice/sound: the server knows the choice; none or the headset chime answer played=false at once), then the
  // microphone opens once it ended; the button reads "Chime..." meanwhile. Released meanwhile = no talk. When the
  // announcement ends the end sound (default the roger beep) plays the same way (announceEnd, from joinTalkChanged).
  // The local sound waits leadMs (the silence the headset sounds start with) so both are heard together. The
  // microphone opens at once (the voice reaches the headsets while the sound plays, both heard together), or with
  // settings.announceWaitChime once the later of the two sounds ended.
  var annPending = null;
  function announceWithSound(target, source) {
    if (annPending) return;
    var mine = annPending = { target: target, source: source }, sid = cfg.settings && cfg.settings.announceSound;
    updateDynamic();
    // Called from the press itself: the audio output is unlocked here (mobile autoplay rules) and the sound fetched.
    VC.ensureAudioCtx(); soundBuffer(sid); soundBuffer(cfg.settings && cfg.settings.announceEndSound);
    var go = function () { if (annPending === mine) { annPending = null; voice.start(target, source); updateDynamic(); } };
    api('POST', '/api/voice/sound', { kind: 'announce', operator: opName, target: { type: target.type, id: target.id || 0 } }, 8000).then(function (r) {
      var d = r && r.data;
      if (!d || !d.ok || !d.played) { go(); return; }
      toast(t('AnnounceSound'));
      var at = Date.now(), headEnd = (d.leadMs || 0) + Math.round((d.durationSec || 0) * 1000), wait = !!(cfg.settings && cfg.settings.announceWaitChime);
      if (!wait) go();
      playSoundLocal(sid, (d.leadMs || 0)).then(function (localEnd) {
        if (wait) setTimeout(go, Math.max(headEnd - (Date.now() - at), localEnd || 0) + 150);
      });
    }, go);
  }
  function announceEnd(target) {
    api('POST', '/api/voice/sound', { kind: 'announce_end', operator: opName, target: { type: target.type, id: target.id || 0 } }, 8000).then(function (r) {
      var d = r && r.data;
      if (d && d.ok && d.played) playSoundLocal(cfg.settings && cfg.settings.announceEndSound, (d.leadMs || 0));
    }, function () {});
  }
  // The operator hears the sound the headsets play (conference start / end, announcement) on this page too.
  // It goes through the page's audio output (the AudioContext the Listen voices use, so it is heard wherever they are,
  // on a phone during a call too), decoded once per sound; a plain <audio> at full volume where that is not possible.
  // Resolves the time in ms from now until the sound ended (0 when nothing plays).
  var sndAudio = null, sndSrc = null, sndBuffers = {};
  function soundBuffer(id) {
    if (!id || id === 'none' || id === 'chime') return Promise.resolve(null);
    if (!sndBuffers[id]) {
      var ctx = VC.ensureAudioCtx();
      var p = sndBuffers[id] = !ctx ? Promise.resolve(null) : fetch('/api/voice/sound-file?id=' + encodeURIComponent(id)).then(function (r) { return r.ok ? r.arrayBuffer() : null; }).then(function (b) {
        return b ? new Promise(function (res) { try { var q = ctx.decodeAudioData(b, res, function () { res(null); }); if (q && q.catch) q.catch(function () { res(null); }); } catch (e) { res(null); } }) : null;
      }).catch(function () { return null; });
      p.then(function (b) { if (!b && sndBuffers[id] === p) delete sndBuffers[id]; });
    }
    return sndBuffers[id];
  }
  function playSoundLocal(id, delayMs) {
    if (!id || id === 'none' || id === 'chime') return Promise.resolve(0);
    var t0 = Date.now(), ctx = VC.ensureAudioCtx();
    return soundBuffer(id).then(function (buf) {
      var wait = Math.max(0, (delayMs || 0) - (Date.now() - t0));
      try { if (sndSrc) sndSrc.stop(); } catch (e) {}
      try { if (sndAudio) sndAudio.pause(); } catch (e) {}
      sndSrc = null;
      if (buf && ctx && ctx.state === 'running') {
        var src = ctx.createBufferSource(), g = ctx.createGain();
        src.buffer = buf; g.gain.value = 1; src.connect(g); g.connect(ctx.destination);
        src.onended = function () { try { g.disconnect(); } catch (e) {} };
        src.start(ctx.currentTime + wait / 1000);
        sndSrc = src;
        return wait + Math.round(buf.duration * 1000);
      }
      setTimeout(function () {
        try { sndAudio = new Audio('/api/voice/sound-file?id=' + encodeURIComponent(id)); sndAudio.muted = false; sndAudio.volume = 1; sndAudio.play().catch(function () {}); } catch (e) {}
      }, wait);
      return wait + (buf ? Math.round(buf.duration * 1000) : 0);
    });
  }

  // Press and release as seen from a button or a key. source: 'pointer' | 'key'.
  // Hold to talk (walkie-talkie, joined) and Announce: the microphone is open while held.
  function pttDown(target, source) {
    if (target.private) { privateDown(target, source); return; }
    selectTarget(target);
    // Walkie-talkie: the players of the place are heard while the button is held (a join left on release, see
    // tailCheck; settings.answerTailSec keeps hearing them that long after they went quiet, default 0).
    if (!phone() && !target.announce && !targetOff(target)) { if (!joinedTo(target)) join(target, true); tailArm(); }
    startTalk(target, source);
  }
  // Answer tail (walkie-talkie): a join made by a press, left once nobody talks and the heard players were quiet.
  var ANSWER_VOICE_LEVEL = 0.08, tailTimer = 0;
  function answerTailMs() { var v = cfg.settings && parseFloat(cfg.settings.answerTailSec); return v > 0 ? Math.min(v, 60) * 1000 : 0; }
  function tailArm() { if (!tailTimer) tailTimer = setInterval(tailCheck, 250); }
  function tailCheck() {
    if (!joined || !joined.tail || phone()) { clearInterval(tailTimer); tailTimer = 0; return; }
    var now = Date.now();
    if (talk || heldBtn || keyHeld) { joined.quietFrom = now; return; }
    (joinHear ? joinHear.ids : []).forEach(function (id) { var l = listens[id]; if (l && l.voiceAt > joined.quietFrom) joined.quietFrom = l.voiceAt; });
    if (now - (joined.quietFrom || now) >= answerTailMs()) leave();
  }
  // The button of a headset row: while held, this operator and that headset talk together, whatever the call mode. It
  // only adds to the current state: nobody leaves a call, a team or a conference. The operator's voice goes to that
  // headset alone (a call talk of this page moves to it meanwhile) and the headset is heard (a Listen for the press
  // when nothing hears it yet). On release the call talk comes back (phone call, unmuted) and that Listen ends.
  // Phone call mode: the same button is a private CALL instead (priv.call): a tap starts it, a second tap (or a
  // tap on another headset, or a call mode change) ends it. The operator's voice follows Mute me while it lasts.
  var priv = null;    // {id, source, listen, call}
  var privOwned = {};  // headsetId -> true: a Listen a press started, ended by privateListenEnd (a quick new press takes it over)
  function privCallMuted() { return !!(joined && joined.muted); }
  function privateDown(target, source) {
    if (priv && priv.call) { var same = priv.id === target.id; privateUp({ id: priv.id }, true); if (same) return; }
    if (priv) return;
    if (!participating) { toast(t('PartOff'), true); return; }
    var tg = { type: 'headset', id: target.id }, why = targetOff(tg);
    if (why) { toast(why, true); return; }
    var isCall = phone() && source !== 'remote';
    priv = { id: target.id, source: isCall ? 'pcall' : source, listen: false, call: isCall };
    var heard = (listens[target.id] && listens[target.id].want) || (joined && conferenceOf(target.id) && conference(confKeyOf(joined.target)) && targetHeadsetIds(joined.target).indexOf(target.id) >= 0);
    if (privOwned[target.id]) priv.listen = true;      // the Listen of a previous press, not ended yet: this press ends it
    else if (!heard) { priv.listen = true; privOwned[target.id] = true; toggleListen(target.id); }
    if (!(isCall && privCallMuted())) voice.start(tg, priv.source);
    updateDynamic();
  }
  // force: also ends a private call (a release of the button does not, a second tap does).
  function privateUp(target, force) {
    var p = priv;
    if (!p || p.id !== target.id) return;
    if (p.call && !force) return;
    priv = null;
    // The call talk of this page to that same headset is not the press: it goes on (a phone call stays unmuted).
    if (talk && talk.key === targetKey({ type: 'headset', id: p.id }) && talk.source !== 'call') voice.stop();
    if (p.listen) privateListenEnd(p.id, Date.now());
    setTimeout(joinTalk, 0);
    updateDynamic();
  }
  // The Listen of a press ends with it (once started: one still starting is waited for, 30 s at most), unless a join or
  // a new press uses it meanwhile.
  // Before Join nothing is heard but the headset of a press: that Listen never outlives its presses.
  function privateListenEnd(id, since) {
    if (!privOwned[id] || (priv && priv.id === id)) return;            // a new press owns it now
    var l = listens[id];
    if (!l || !l.want || (joinHear && joinHear.ids.indexOf(id) >= 0)) { delete privOwned[id]; return; }   // gone, or the join uses it
    if (l.pendingStart || l.status === 'starting') { if (Date.now() - since < 30000) { setTimeout(function () { privateListenEnd(id, since); }, 500); return; } }
    delete privOwned[id];
    listenStop(id);
  }
  function pttUp(target, source) {
    if (target.private) { privateUp(target); return; }
    if (annPending && annPending.source === source && targetKey(annPending.target) === targetKey(target)) { annPending = null; updateDynamic(); return; }
    if (talk && talk.key === targetKey(target) && talk.source === source) stopTalk();
  }

  function targetOfButton(btn) {
    var type = btn.getAttribute('data-target-type') || btn.getAttribute('data-target');
    if (btn.hasAttribute('data-announce')) return type === 'group' ? { type: 'group', id: parseInt(btn.getAttribute('data-target-id'), 10) || 0, announce: true } : { type: 'all', id: 0, announce: true };
    if (type === 'all') return { type: 'all', id: 0 };
    return { type: type, id: parseInt(btn.getAttribute('data-target-id'), 10) || 0, private: btn.hasAttribute('data-private') };
  }

  // Delegated pointer handling: buttons are rebuilt only when groups change and never while held.
  var heldBtn = null, heldId = null;
  document.addEventListener('pointerdown', function (e) {
    var btn = e.target.closest && e.target.closest('.ptt');
    if (!btn || btn.disabled) return;
    if (!e.isPrimary || e.button > 0) return;      // second finger, right/middle/aux button
    if (heldBtn) return;                           // one held button at a time
    e.preventDefault();
    heldBtn = btn; heldId = e.pointerId;
    holdPointer = !phone();
    try { btn.setPointerCapture(e.pointerId); } catch (x) {}
    pttDown(targetOfButton(btn), 'pointer');
  });
  function releasePointer(e) {
    if (!heldBtn) return;
    if (e && e.pointerId !== undefined && e.pointerId !== heldId) return;   // another pointer
    var btn = heldBtn;
    heldBtn = null; heldId = null;
    holdPointer = false;
    pttUp(targetOfButton(btn), 'pointer');
    if (pendingRender && !(talk && talk.source === 'pointer')) { pendingRender = false; renderAll(); }
    if (btn.hasAttribute('data-private')) updateDynamic();   // a row button changes kind (call / hang up) once let go
  }
  document.addEventListener('pointerup', releasePointer);
  document.addEventListener('pointercancel', releasePointer);
  document.addEventListener('lostpointercapture', function (e) { if (heldBtn && e.target === heldBtn) releasePointer(e); });
  document.addEventListener('contextmenu', function (e) { if (e.target.closest && (e.target.closest('.ptt') || e.target.closest('.tile'))) e.preventDefault(); });
  // Keyboard activation of a focused talk button is handled by keydown/keyup below.
  document.addEventListener('click', function (e) {
    var btn = e.target.closest && e.target.closest('.ptt');
    if (btn) e.preventDefault();
  });

  function isTyping(el) {
    if (!el || !el.tagName) return false;
    var tag = el.tagName;
    return tag === 'INPUT' && el.type !== 'checkbox' && el.type !== 'button' && el.type !== 'color' || tag === 'TEXTAREA' || tag === 'SELECT' || el.isContentEditable;
  }
  function isHotkey(e) { return window.VRHMHotkey.matches(e, hotkeyValue()); }
  var keyHeld = null, keyTarget = null;
  document.addEventListener('keydown', function (e) {
    if (e.key === 'Escape') { cancelDrag(); closeMenu(); closeOverlays(); return; }
    if (overlayOpen()) return;                       // the settings sheet or a dialog is open: no talk key
    if (e.ctrlKey || e.altKey || e.metaKey) return;
    if (isTyping(e.target)) return;
    var target = null;
    if (isHotkey(e)) {
      if ((joined || other()) && phone()) { e.preventDefault(); if (!e.repeat) pressMute(); return; }   // phone call: the hotkey mutes / unmutes
      target = joined ? joined.target : selected;
    }
    else if (e.key === 'Enter' && e.target.closest && e.target.closest('.ptt')) target = targetOfButton(e.target.closest('.ptt'));
    if (!target) return;
    e.preventDefault();
    if (e.repeat) return;
    keyHeld = e.key; keyTarget = target;
    pttDown(target, 'key');
  });
  document.addEventListener('keyup', function (e) {
    if (keyHeld === null) return;
    if (!(isHotkey(e) || e.key === keyHeld)) return;
    e.preventDefault();
    keyHeld = null;
    var tg = keyTarget; keyTarget = null;
    if (tg) pttUp(tg, 'key');                        // a row press (private talk) or an announcement still chiming too
    if (talk && talk.source === 'key') stopTalk();
  });
  // Losing focus or hiding the page releases a held talk: a stuck open microphone is worse than a cut word.
  // Focus loss releases a held talk only: a phone call keeps going (the operator may be in another app or tab).
  // A hidden tab ends every other talk, a closing page ends everything.
  // A held button or key is released as if let go: a row press ends its private talk and its Listen, an
  // announcement still chiming does not start.
  function releaseHeld() {
    if (heldBtn) { var b = heldBtn; heldBtn = null; heldId = null; holdPointer = false; pttUp(targetOfButton(b), 'pointer'); }
    if (keyTarget) { var k = keyTarget; keyTarget = null; keyHeld = null; pttUp(k, 'key'); }
    if (annPending && annPending.source !== 'remote') { annPending = null; updateDynamic(); }
    if (priv && priv.source !== 'remote') privateUp({ id: priv.id });   // a private call (phone mode) goes on
  }
  function resetHeld() {
    heldBtn = null; heldId = null; holdPointer = false; keyHeld = null; keyTarget = null;
    if (pendingRender) { pendingRender = false; renderAll(); }
  }
  window.addEventListener('blur', function () {
    releaseHeld();
    if (talk && talk.source !== 'call' && talk.source !== 'pcall' && talk.source !== 'remote') stopTalk();   // a remote (Stream Deck) talk keeps going: the operator is at the deck, not in this window
    resetHeld();
  });
  document.addEventListener('visibilitychange', function () {
    if (!document.hidden) return;
    releaseHeld();
    if (talk && talk.source !== 'remote' && talk.source !== 'call' && talk.source !== 'pcall') stopTalk();   // remote talk: guarded by remoteGuard (key up, max duration, lost link)
    resetHeld();
  });
  window.addEventListener('pagehide', function () {
    voice.close();
    talk = null;
    // Every Listen of this page (a join, a press, a manual one), unless another page still plays it.
    var heardIds = numericListenIds();
    (joinHear ? joinHear.ids : []).forEach(function (id) { if (heardIds.indexOf(id) < 0) heardIds.push(id); });
    if (heardIds.length && navigator.sendBeacon) { try { navigator.sendBeacon('/api/voice/listen', new Blob([JSON.stringify({ headsetIds: heardIds, on: false, ifUnused: true })], { type: 'application/json' })); } catch (e) {} }
    try { fetch('/api/voice/state?leave=1', { keepalive: true, headers: { 'X-VRHM-Device': myDevice() } }).catch(function () {}); } catch (e) {}
    Object.keys(listens).forEach(function (k) { VC.deleteSession(listens[k].location); });
  });

  // ---- remote push to talk (Stream Deck key) -------------------------------------------------------
  // The Stream Deck plugin posts commands to /api/voice/remote-ptt for the operator name of THIS page, so the
  // browser microphone of this PC is the one that talks. A remote talk is a LEASE: the key down carries a holdId,
  // the plugin repeats a 'hold' heartbeat with it while the key is held and ends with an 'up' with the same holdId.
  // This page stops only the remote talk whose holdId matches, and drops it when no heartbeat arrives within
  // REMOTE_LEASE_MS (lost key up, plugin crash, deck unplugged). The server queues the commands in app_kv; the SSE
  // app_kv counter nudges this page (LiveEvents, shared stream, nudge reads limited to 4 per second), which then reads
  // GET /api/voice/remote-ptt. Without the push channel the page polls every 1.5 s, and every 1 s while a remote talk is
  // held. A remote talk runs through the same startTalk / stopTalk chain as the buttons (ordered requests, stop on
  // failure, late-start undo). A local press (button or key) is never overridden. It is released by: the key up,
  // the lease, the PTT maximum duration, or no successful read of the queue for REMOTE_LINK_LOST_MS. The lease guard
  // runs from a Worker timer so a hidden tab (throttled timers) cannot delay a release.
  // Several pages with the same operator name: each registers its pageId on every read, the server lists the live
  // pages oldest first and only the first one (the owner) answers key downs; the others show a warning banner.
  var REMOTE_MAX_AGE_MS = 5000;      // a key down older than this was not meant for now
  var REMOTE_ONESHOT_MAX_AGE_MS = 15000; // join / leave / mute / mode: a state to reach, still worth applying late on a slow server
  var REMOTE_FIRST_READ_MS = 2000;   // first read after load: nothing older than this is replayed
  var REMOTE_LEASE_MS = 5000;        // held, and no heartbeat of the holdId for this long: release
  var REMOTE_LINK_LOST_MS = 7000;    // held, and every read failed for this long: release
  var REMOTE_NUDGE_MIN_MS = 250;     // at most 4 nudge-triggered reads per second
  var maxTalkSec = 600;              // PTT maximum duration, refreshed from /api/voice/state
  // One id per browser tab, kept across a reload (sessionStorage): a refreshed page is the same page, not a duplicate.
  var pageId = (function () {
    var k = 'vrhm-talk-page', v = '';
    try { v = sessionStorage.getItem(k) || ''; } catch (e) {}
    if (!/^[a-z0-9]{8,40}$/.test(v)) {
      v = ('000000000' + Date.now().toString(36)).slice(-9) + Math.random().toString(36).slice(2, 8);
      try { sessionStorage.setItem(k, v); } catch (e) {}
    }
    return v;
  })();
  var remote = { seq: null, busy: false, again: false, timer: 0, holdId: '', beatAt: 0, deadline: 0, failSince: 0,
                 pages: [], lastStart: 0, nudgeTimer: 0, worker: null, hiddenSince: 0 };

  function remoteHeld() { return !!(talk && talk.source === 'remote'); }
  function remotePending() { return !!(annPending && annPending.source === 'remote'); }   // a Stream Deck announcement still chiming
  function remoteIsOwner() { return !remote.pages.length || remote.pages[0] === pageId; }

  function remoteRelease() {
    if (!remoteHeld()) return;
    toast(t('RemoteReleased'), true);
    remote.holdId = '';
    stopTalk();
  }

  function remoteApply(cmd, firstRead) {
    if (firstRead && cmd.ageMs > REMOTE_FIRST_READ_MS) return;
    var mine = (remoteHeld() || remotePending()) && cmd.holdId === remote.holdId;
    if (cmd.action === 'hold') {
      if (mine) remote.beatAt = Date.now();
      return;
    }
    if (cmd.action === 'up') {
      if (mine) { remote.holdId = ''; stopTalk(); }   // stopTalk also drops an announcement still chiming
      return;
    }
    var oneShot = /^(join|leave|mute|unmute|phone|walkie)$/.test(cmd.action);
    if (cmd.ageMs > (oneShot ? REMOTE_ONESHOT_MAX_AGE_MS : REMOTE_MAX_AGE_MS)) return;
    if (!remoteIsOwner()) return;                     // another page with this operator name answers
    var tg = cmd.target || {};
    // One-shot commands (Stream Deck): join / leave a place, mute / unmute, call mode.
    if (cmd.action === 'join') {
      if (tg.type === 'all' || tg.type === 'group' || tg.type === 'headset') join({ type: tg.type, id: tg.type === 'all' ? 0 : (parseInt(tg.id, 10) || 0) });
      return;
    }
    if (cmd.action === 'leave') { leave(); return; }
    if (cmd.action === 'mute' || cmd.action === 'unmute') { if (joined && joined.muted !== (cmd.action === 'mute')) toggleMute(); return; }
    if (cmd.action === 'phone' || cmd.action === 'walkie') { window.CallMode.set(cmd.action); return; }
    if (cmd.action !== 'down') return;
    if (tg.type !== 'all' && tg.type !== 'group' && tg.type !== 'headset') return;
    if (talk && talk.source !== 'remote') return;     // a local press wins
    var rt = { type: tg.type, id: tg.type === 'all' ? 0 : (parseInt(tg.id, 10) || 0), announce: !!tg.announce };
    if (!phone() && !rt.announce && !targetOff(rt)) { if (!joinedTo(rt)) join(rt, true); tailArm(); }   // walkie-talkie: hear the answer
    startTalk(rt, 'remote');
    if (remoteHeld() || remotePending()) {
      remote.holdId = cmd.holdId;
      remote.beatAt = Date.now();
      remote.deadline = Date.now() + maxTalkSec * 1000;
      remoteSchedule();
    }
  }

  // Talk pages of THIS browser (other tabs, the Video Monitor dock): they share the operator name of the
  // device, so they are no conflict. Each page says hello on a BroadcastChannel every 3 s; only a page of the
  // same name that is not one of them (another device, another browser) shows the warning.
  var localPages = {}, pagesCh = null;
  function pagesHello() { if (pagesCh) try { pagesCh.postMessage({ pageId: pageId, op: opName || '' }); } catch (e) {} }
  function pagesStart() {
    try { pagesCh = new BroadcastChannel('vrhm-talk-pages'); } catch (e) { pagesCh = null; return; }
    pagesCh.onmessage = function (e) {
      var d = e.data || {};
      if (!d.pageId || d.pageId === pageId) return;
      if (!localPages[d.pageId]) { localPages[d.pageId] = Date.now(); remoteBanner(); pagesHello(); }
      localPages[d.pageId] = Date.now();
    };
    pagesHello();
    setInterval(pagesHello, 3000);
  }
  function remoteBanner() {
    var el = $('ban-dup');
    if (!el) return;
    var now = Date.now();
    var foreign = remote.pages.filter(function (p) { return p !== pageId && !(localPages[p] && now - localPages[p] < 10000); });
    el.hidden = foreign.length === 0;
  }

  function remoteFetch() {
    if (!opName) return Promise.resolve();
    if (remote.busy) { remote.again = true; return Promise.resolve(); }
    remote.busy = true;
    remote.lastStart = Date.now();
    var first = remote.seq === null;
    var q = '/api/voice/remote-ptt?operator=' + encodeURIComponent(opName) + '&pageId=' + pageId + (first ? '' : '&after=' + remote.seq);
    // The owner page reports what it does, for a remote (Stream Deck) to show it.
    if (!first && remoteIsOwner()) q += '&state=' + encodeURIComponent(JSON.stringify({ joined: joined ? { type: joined.target.type, id: joined.target.id || 0 } : null, muted: !!(joined && joined.muted), mode: phone() ? 'phone' : 'walkie', talking: !!talk }));
    return api('GET', q, undefined, 3000).then(function (r) {
      var d = r.data || {};
      if (!r.ok || d.ok === false) throw new Error('remote');
      remote.failSince = 0;
      remote.pages = d.pages || [];
      remoteBanner();
      // First successful read: adopt the current sequence and only replay what happened in the last 2 s.
      (d.commands || []).forEach(function (c) {
        if (first || c.seq > remote.seq) remoteApply(c, first);
      });
      var top = first ? (d.seq || 0) : remote.seq;
      (d.commands || []).forEach(function (c) { if (c.seq > top) top = c.seq; });
      remote.seq = top;
    }).catch(function () {
      if (!remote.failSince) remote.failSince = Date.now();
    }).then(function () {
      remote.busy = false;
      if (remote.again) { remote.again = false; remoteFetch(); }
    });
  }

  // SSE nudge: read at once, but never more than REMOTE_NUDGE_MIN_MS apart (trailing read).
  function remoteNudge() {
    var wait = remote.lastStart + REMOTE_NUDGE_MIN_MS - Date.now();
    if (wait <= 0) { remoteFetch(); return; }
    if (remote.nudgeTimer) return;
    remote.nudgeTimer = setTimeout(function () { remote.nudgeTimer = 0; remoteFetch(); }, wait);
  }

  function remoteSchedule() {
    clearTimeout(remote.timer);
    var pushUp = !!(window.LiveEvents && window.LiveEvents.isConnected());
    remote.timer = setTimeout(function () { remoteFetch().then(remoteSchedule); }, remoteHeld() ? 1000 : (pushUp ? 8000 : 1500));
  }

  function remoteGuard() {
    if (!remoteHeld()) return;
    var now = Date.now();
    if (now > remote.deadline) { remoteRelease(); return; }
    if (now - remote.beatAt > REMOTE_LEASE_MS) { remoteRelease(); return; }
    if (remote.failSince && now - remote.failSince > REMOTE_LINK_LOST_MS) { remoteRelease(); return; }
    // No Worker (blocked): timers of a hidden tab are throttled, so do not keep a talk going unseen.
    if (!remote.worker && document.hidden && remote.hiddenSince && now - remote.hiddenSince > REMOTE_LEASE_MS) remoteRelease();
  }

  // 1 s tick while a remote talk is held: lease check and queue read. Driven by a Worker, whose timers are not
  // throttled in a background tab; plain setInterval when a Worker cannot be created.
  function remoteTick() {
    remoteGuard();
    if (remoteHeld() && !remote.busy) remoteFetch();
  }
  function remoteStartTicker() {
    try {
      var url = URL.createObjectURL(new Blob(['setInterval(function () { postMessage(1); }, 1000);'], { type: 'text/javascript' }));
      var w = new Worker(url);
      w.onmessage = remoteTick;
      w.onerror = function () { if (remote.worker) { remote.worker = null; setInterval(remoteTick, 1000); } };
      remote.worker = w;
      URL.revokeObjectURL(url);
      return;
    } catch (e) { remote.worker = null; }
    setInterval(remoteTick, 1000);
  }

  function remoteStart() {
    pagesStart();
    // voice_remote moves only when a remote command (Stream Deck key) is queued; app_kv moved several
    // times a second for other reasons and made every Talk page read its queue that often.
    if (window.LiveEvents) window.LiveEvents.subscribe('voice_remote', remoteNudge);
    document.addEventListener('visibilitychange', function () { remote.hiddenSince = document.hidden ? Date.now() : 0; });
    remote.hiddenSince = document.hidden ? Date.now() : 0;
    remoteStartTicker();
    remoteFetch().then(remoteSchedule);
  }

  // ---- listen (WHEP) --------------------------------------------------------------------------
  var listens = {};   // headsetId -> {want, status:'starting'|'on', micPath, audio, pc, ctxSrc, gain, viaBus, analyser, buf, retryN, retryTimer, seq, missing, blocked}

  // Every Listen is mixed into one output behind a loop guard: PC speakers -> headset microphone -> Listen
  // would squeal as well. Resolves null where that is not possible (the <audio> elements then play).
  var listenBusReady = null, listenLoopShown = false;
  function listenBus() {
    if (!listenBusReady) {
      listenBusReady = VC.createGuard({ maxLagMs: 3000, agc: false }, function (s) {
        if (s.active && !listenLoopShown) toast(t('ListenLoop'), true);
        if (s.active) listenLoopHeard();
        listenLoopShown = s.active;
      }).then(function (g) {
        if (g) { g.connect(VC.ensureAudioCtx().destination); if (VC.played && VC.played()) g.connect(VC.played()); }   // played: echo reference of the operator microphone
        return g;
      });
    }
    return listenBusReady;
  }

  // Headset next to the PC: its microphone hears the PC speakers, so everything said there comes out of them a moment
  // later, again and again. A guard per Listen notices that the sound of this headset comes back to itself (nothing
  // else can cause that) and turns this Listen down. Not for a conference, which carries the other players too.
  // The same guard levels a quiet headset microphone (PTT.listen_agc), a conference included.
  function listenNear(hid, l, my) {
    var s = {}; Object.keys(cfg.settings || {}).forEach(function (k) { s[k] = cfg.settings[k]; });
    if (lsGet('vrhm-talk-agc')) s.listenAgc = lsGet('vrhm-talk-agc') === '1';   // Auto gain switch of the settings sheet (this browser)
    var o = VC.listenGuardOptions(s);
    if (!/^\d+$/.test(String(hid))) o.near = false;
    l.nearOn = o.near;
    if (!o.near && !o.agc) return Promise.resolve(null);
    return VC.createGuard(o, function (s) {
      if (s.recent) { if (l.onRecent) l.onRecent(s); return; }
      var db = my === l.seq && s.cutDb <= -3 ? s.cutDb : 0;
      if (db !== (l.nearDb || 0)) { l.nearDb = db; l.nearState = s; updateDynamic(); }
    });
  }

  // That guard needs a loud return. The quiet one is found with a short soft sweep from the PC speakers when a Listen
  // starts: a headset microphone that hears it is next to the PC (measured: likeness peak 14 - 30 times the background
  // for a headset in the room, 4 without). One sweep serves all the Listens started together.
  var NEAR_PC_GAIN = 0.06, PROBE_SEC = 0.6, PROBE_LEVEL = 0.1, PROBE_PEAK = 8, probeTimer = 0;
  function probeWave(rate) {
    var n = Math.round(PROBE_SEC * rate), w = new Float32Array(n), p = 0;
    for (var i = 0; i < n; i++) { p += (500 + 2500 * i / n) / rate; w[i] = PROBE_LEVEL * Math.sin(2 * Math.PI * p) * Math.sin(Math.PI * i / n); }
    return w;
  }
  // Peak of the likeness between the sweep and what a microphone delivered, over its background.
  function probePeak(heard, rate) {
    var w = probeWave(rate), n = w.length, i, s, best = 0, sum = 0, p = 0, shifts = heard.length - n;
    for (i = n - 1; i > 0; i--) w[i] -= 0.9 * w[i - 1];
    if (shifts < rate * 0.5) return 0;
    for (i = 0; i < n; i++) p += heard[i] * heard[i];
    for (s = 0; s < shifts; s++) {
      var c = 0;
      for (i = 0; i < n; i++) c += w[i] * heard[s + i];
      c = c * c / (p + 1e-7);
      sum += c; if (c > best) best = c;
      p += heard[s + n] * heard[s + n] - heard[s] * heard[s];
    }
    return Math.sqrt(best / (sum / shifts + 1e-30));
  }
  function nearProbe() {
    probeTimer = 0;
    var ctx = VC.ensureAudioCtx(), list = Object.keys(listens).map(function (k) { return [k, listens[k]]; }).filter(function (x) { return x[1].near && x[1].nearOn && !x[1].probed; });
    if (!list.length || !ctx || ctx.state !== 'running') return;
    list.forEach(function (x) { x[1].probed = true; });
    var w = probeWave(ctx.sampleRate), b = ctx.createBuffer(1, w.length, ctx.sampleRate), src = ctx.createBufferSource();
    b.getChannelData(0).set(w); src.buffer = b; src.connect(ctx.destination); src.start();
    setTimeout(function () {
      list.forEach(function (x, i) {
        var l = x[1];
        l.onRecent = function (m) {
          l.onRecent = null;
          setTimeout(function () {                 // one headset at a time: the search takes a moment
            l.probePeak = probePeak(m.recent, m.rate);
            if (l.probePeak < PROBE_PEAK || listens[x[0]] !== l) return;
            l.nearPc = true; applyHalfDuplex(); updateDynamic();
          }, i * 60);
        };
        if (l.near) l.near.port.postMessage({ recent: 2.1 });
      });
    }, 2000);
  }

  function listenTeardownMedia(l) {
    l.seq = (l.seq || 0) + 1;
    clearTimeout(l.retryTimer);
    VC.deleteSession(l.location); l.location = '';
    if (l.pc) { var pc = l.pc; l.pc = null; pc.ontrack = null; pc.onconnectionstatechange = null; try { pc.close(); } catch (e) {} }
    if (l.ctxSrc) { try { l.ctxSrc.disconnect(); } catch (e) {} l.ctxSrc = null; }
    if (l.gain) { try { l.gain.disconnect(); } catch (e) {} l.gain = null; }
    if (l.echo) {
      try { if (l.echoRef) l.echoRef.disconnect(l.echo); } catch (e) {}
      try { l.echo.disconnect(); l.echo.port.postMessage('stop'); } catch (e) {}
      l.echo = l.echoRef = null;
    }
    if (l.near) { try { l.near.disconnect(); l.near.port.postMessage('stop'); } catch (e) {} l.near = null; }
    l.nearDb = 0;
    l.analyser = null; l.viaBus = false;
    if (l.audio) { try { l.audio.pause(); } catch (e) {} l.audio.srcObject = null; }
  }

  function numericListenIds() { return Object.keys(listens).filter(function (k) { return /^\d+$/.test(k); }).map(Number); }
  // Ends a Listen here and on the server, unless another page (another operator, a Video Monitor tile) still plays it.
  function listenStop(hid) {
    listenStopLocal(hid);
    api('POST', '/api/voice/listen', { headsetId: hid, on: false, ifUnused: true }, 15000).catch(function () {});
  }
  function listenStopLocal(hid) {
    var l = listens[hid];
    if (!l) return;
    l.want = false;
    listenTeardownMedia(l);
    delete listens[hid];
    updateDynamic();
  }

  function listenScheduleRetry(hid, l) {
    if (!l.want) return;
    listenTeardownMedia(l);
    l.retryN = (l.retryN || 0) + 1;
    // Quick first retries: the server answers once the path is published, so a miss is usually a
    // few hundred ms early; then the old pace for a publisher that really takes time.
    var delay = l.retryN <= 5 ? 300 : (l.retryN <= 15 ? 1500 : 5000);
    l.retryTimer = setTimeout(function () { if (l.want && listens[hid] === l) listenConnect(hid, l); }, delay);
  }

  function listenConnect(hid, l) {
    var base = VC.webrtcBase(cfg, 'whep');
    if (!base || !l.micPath) return;
    listenTeardownMedia(l);
    var my = l.seq;
    var pc = new RTCPeerConnection();
    l.pc = pc;
    pc.addTransceiver('audio', { direction: 'recvonly' });
    pc.ontrack = function (evt) {
      if (my !== l.seq) return;
      // Smallest browser jitter buffer: a LAN stream needs almost none, and the default adds delay.
      try { if (evt.receiver) { if ('jitterBufferTarget' in evt.receiver) evt.receiver.jitterBufferTarget = 0; if ('playoutDelayHint' in evt.receiver) evt.receiver.playoutDelayHint = 0; } } catch (e) {}
      var stream = (evt.streams && evt.streams[0]) ? evt.streams[0] : new MediaStream([evt.track]);
      if (!l.audio) { l.audio = new Audio(); l.audio.autoplay = true; l.audio.setAttribute('playsinline', ''); }
      l.audio.srcObject = stream;
      listenSetMute(hid, l);
      var p = l.audio.play();
      l.blocked = false;
      if (p && p.catch) p.catch(function () { l.blocked = true; updateDynamic(); });
      var ctx = VC.ensureAudioCtx();
      if (ctx) {
        try {
          l.ctxSrc = ctx.createMediaStreamSource(stream);
          l.analyser = ctx.createAnalyser();
          l.analyser.fftSize = 512;
          l.buf = new Uint8Array(l.analyser.fftSize);
          l.ctxSrc.connect(l.analyser);
          l.gain = ctx.createGain();
          l.ctxSrc.connect(l.gain);
          // The headset microphone hears the operator in the headset speaker: take that out of this Listen.
          VC.createGuard({ maxLagMs: 3000, external: true }, function (s) { l.echoState = s; }).then(function (n) {
            if (!n) return null;
            if (my !== l.seq || !l.gain) { n.port.postMessage('stop'); return null; }
            return voice.output().then(function (ref) {
              if (my !== l.seq || !l.gain) { n.port.postMessage('stop'); return; }
              ref.connect(n, 0, 1);
              l.ctxSrc.disconnect(); l.ctxSrc.connect(n);
              n.connect(l.analyser); n.connect(l.gain);
              l.echo = n; l.echoRef = ref;
              listenSetMute(hid, l);
            });
          }).catch(function () {});
          listenBus().then(function (bus) {
            if (!bus || my !== l.seq || !l.gain) return null;
            return listenNear(hid, l, my).then(function (n) {
              if (my !== l.seq || !l.gain) { if (n) n.port.postMessage('stop'); return; }
              if (n) { l.gain.connect(n); n.connect(bus); l.near = n; if (!l.probed && l.nearOn) { clearTimeout(probeTimer); probeTimer = setTimeout(nearProbe, 1200); } } else l.gain.connect(bus);
              l.viaBus = true;
              listenSetMute(hid, l);
            });
          });
        } catch (e) { l.analyser = null; }
      }
      l.status = 'on';
      startMeters();
      updateDynamic();
    };
    pc.onconnectionstatechange = function () {
      if (my !== l.seq) return;
      var s = pc.connectionState;
      if (s === 'connected') l.retryN = 0;
      if (s === 'failed' || s === 'closed' || s === 'disconnected') listenScheduleRetry(hid, l);
    };
    VC.signal(base + '/' + encodeURI(l.micPath) + '/whep', pc).then(function (r) {
      if (my !== l.seq) { VC.deleteSession(r.location); return null; }
      l.location = r.location;
      return pc.setRemoteDescription({ type: 'answer', sdp: r.sdp });
    }).catch(function () {
      if (my !== l.seq) return;
      listenScheduleRetry(hid, l);   // the publisher can take a few seconds to appear (404): keep trying
    });
  }

  function listenAttach(hid, micPath) {
    var l = listens[hid] || (listens[hid] = { want: true });
    l.want = true; l.micPath = micPath; l.status = 'starting'; l.retryN = 0; l.missing = 0;
    listenConnect(hid, l);
    updateDynamic();
  }

  function toggleListen(hid) {
    VC.ensureAudioCtx();
    var l = listens[hid];
    var h = headsetById(hid);
    var hname = h ? h.name : ('#' + hid);
    if (l && l.want) {
      if (l.pendingStart) return;
      if (l.blocked && l.audio) { l.blocked = false; try { l.audio.play(); } catch (e) {} updateDynamic(); return; }
      if (l.nearPc) { l.nearPc = false; applyHalfDuplex(); updateDynamic(); return; }   // turned down next to the PC: full volume first
      listenStop(hid);
      return;
    }
    var srv = serverListenFor(hid);
    if (srv && srv.micPath) { listenAttach(hid, srv.micPath); return; }   // someone else started it: just hear it here
    l = listens[hid] = { want: true, status: 'starting', pendingStart: true };
    updateDynamic();
    api('POST', '/api/voice/listen', { headsetId: hid, on: true, operator: opName }, 40000).then(function (r) {
      var d = r.data || {};
      if (listens[hid] !== l || !l.want) {
        if (d.ok) api('POST', '/api/voice/listen', { headsetId: hid, on: false }, 15000).catch(function () {});
        return;
      }
      l.pendingStart = false;
      if (r.ok && d.ok && d.micPath) { listenAttach(hid, d.micPath); return; }
      delete listens[hid];
      toast(t('ListenFailed', hname, d.error || t('ErrGeneric')), true);
      updateDynamic();
    }).catch(function () {
      // timeout or network error: the server may still have started it, so ask for it to be stopped
      api('POST', '/api/voice/listen', { headsetId: hid, on: false }, 15000).catch(function () {});
      if (listens[hid] === l) { delete listens[hid]; toast(t('ListenFailed', hname, t('ErrGeneric')), true); updateDynamic(); }
    });
  }

  // Listen to a group or to everyone. The server answers which headsets can be heard and why the others cannot,
  // then starts all of them in one request. A second press stops every listen of that target.
  var listenTargets = {};   // target key -> true while its button is on, 'busy' while it starts
  function targetHeadsetIds(tg) {
    if (tg.type === 'all') return headsets.map(function (h) { return h.id; }).filter(inScope);
    var g = groupById(tg.id);
    return g ? g.headsetIds : [];
  }
  function listenedIn(tg) { return targetHeadsetIds(tg).filter(function (id) { return listens[id] && listens[id].want; }); }
  function toggleListenTarget(tg) {
    VC.ensureAudioCtx();
    var key = targetKey(tg);
    if (listenTargets[key] === 'busy') return;
    if (listenTargets[key]) {
      var ids = listenedIn(tg).filter(function (id) { return !listens[id].pendingStart; });
      delete listenTargets[key];
      ids.forEach(listenStopLocal);
      if (ids.length) api('POST', '/api/voice/listen', { headsetIds: ids, on: false, ifUnused: true }, 30000).catch(function () {});
      updateDynamic();
      return;
    }
    listenTargets[key] = 'busy';
    updateDynamic();
    var started = [];
    var fail = function () {
      started.forEach(function (id) { if (listens[id] && listens[id].pendingStart) delete listens[id]; });
      delete listenTargets[key];
      updateDynamic();
    };
    api('GET', '/api/voice/listen-target?operator=' + encodeURIComponent(opName) + '&type=' + tg.type + '&id=' + (tg.id || 0), undefined, 8000).then(function (r) {
      var d = r.data || {};
      if (!r.ok || !d.ok) throw new Error(d.error || '');
      var skipped = (d.skipped || []).map(function (s) { return s.name + ' (' + t(s.reason === 'off' ? 'ListenSkipOff' : 'ListenSkipOffline') + ')'; }).join(', ');
      if (!d.headsets.length) { fail(); toast(t('ListenNobody', skipped || '-'), true); return null; }
      var skippedOff = (d.skipped || []).filter(function (s) { return s.reason === 'off'; }).map(function (s) { return s.name + ' (' + t('ListenSkipOff') + ')'; }).join(', ');
      if (skippedOff) toast(t('ListenSkipped', skippedOff));   // a disconnected headset is expected to be left out: no message
      d.headsets.forEach(function (h) {
        if (listens[h.id] && listens[h.id].want) return;
        var srv = serverListenFor(h.id);
        if (srv && srv.micPath && srv.state !== 'starting') { listenAttach(h.id, srv.micPath); return; }
        listens[h.id] = { want: true, status: 'starting', pendingStart: true };
        started.push(h.id);
      });
      updateDynamic();
      if (!started.length) { listenTargets[key] = true; updateDynamic(); return null; }
      return api('POST', '/api/voice/listen', { headsetIds: started, on: true, operator: opName }, 60000).then(function (r2) {
        var errs = [];
        ((r2.data && r2.data.results) || []).forEach(function (x) {
          var l = listens[x.headsetId];
          if (!l && x.ok) api('POST', '/api/voice/listen', { headsetId: x.headsetId, on: false, ifUnused: true }, 15000).catch(function () {});   // no longer wanted
          if (!l || !l.pendingStart) return;
          l.pendingStart = false;
          if (x.ok && x.micPath) { listenAttach(x.headsetId, x.micPath); return; }
          delete listens[x.headsetId];
          var h = headsetById(x.headsetId);
          errs.push((h ? h.name : '#' + x.headsetId) + ' (' + (x.error || t('ErrGeneric')) + ')');
        });
        if (!r2.data || !r2.data.results) throw new Error((r2.data && r2.data.error) || '');
        listenTargets[key] = true;
        if (errs.length) toast(t('ListenSkipped', errs.join(', ')), true);
        updateDynamic();
      });
    }).catch(function (e) {
      if (started.length) api('POST', '/api/voice/listen', { headsetIds: started, on: false }, 30000).catch(function () {});
      fail();
      toast((e && e.message) || t('ErrGeneric'), true);
    });
  }

  // ---- join / leave: one place at a time (a headset, a group or everybody) --------------------------
  // Joining hears the place at once: the conference of the place when it runs (conf/<key>/ops), else a Listen on each
  // headset (joinHear.ids: the Listens the join started; those end with it, the ones that were on before stay). The
  // microphone follows the call mode: phone call = open while joined unless muted (talk source 'call', renewed by
  // voice_client), walkie-talkie = only while the Hold to talk button or the hotkey is held.
  var joined = null;          // {key, target, muted, at}
  var joinHear = null;        // {key, ids, tryAt}
  function confKeyOf(tg) { return tg.type === 'all' ? 'all' : tg.type === 'group' ? 'g' + tg.id : ''; }
  function joinedTo(tg) { return !!(joined && joined.key === targetKey(tg)); }
  // Headsets this join hears through a Listen: none while the conference of the place runs.
  function joinWantIds(j) {
    if (!j) return [];
    if (j.target.type === 'headset') return [j.target.id];
    var c = conference(confKeyOf(j.target));
    if (c && c.running && !c.waiting) return [];
    return targetHeadsetIds(j.target).filter(function (id) { return !conferenceOf(id); });
  }
  function joinSync() {
    var j = joined, keep = joinWantIds(j);
    if (joinHear && (!j || joinHear.key !== j.key)) {
      callHearStop(joinHear, keep);
      joinHear = j ? { key: j.key, ids: joinHear.ids.filter(function (id) { return keep.indexOf(id) >= 0; }) } : null;
    } else if (joinHear) {
      var drop = joinHear.ids.filter(function (id) { return keep.indexOf(id) < 0; });
      if (drop.length) { callHearStop({ key: '', ids: drop }, keep); joinHear.ids = joinHear.ids.filter(function (id) { return keep.indexOf(id) >= 0; }); }
    }
    if (j && !joinHear) joinHear = { key: j.key, ids: [] };
    if (j && keep.length && Date.now() - (joinHear.tryAt || 0) > 15000) callHearStart(j.target, keep);
    var ck = j ? confKeyOf(j.target) : '';
    Object.keys(confHear).forEach(function (k) { if (k !== ck) delete confHear[k]; });
    if (ck) confHear[ck] = true;
    syncConferences();
  }
  // The microphone of a joined place, after a join, a mute change or a call mode change.
  function joinTalk() {
    if (priv && priv.call) {
      var pk = targetKey({ type: 'headset', id: priv.id }), onP = !!(talk && talk.key === pk);
      if (privCallMuted() && onP) voice.stop();
      else if (!privCallMuted() && !onP && (!talk || talk.source === 'call')) voice.start({ type: 'headset', id: priv.id }, 'pcall');
      return;
    }
    var j = joined, want = !!(j && phone() && !j.muted);
    if (want && !(talk && talk.key === j.key)) { if (!talk || talk.source === 'call') startTalk(j.target, 'call'); }
    else if (!want && talk && talk.source === 'call') stopTalk();
  }
  // byPress: a join made by a walkie-talkie press, left by the answer tail once everybody is quiet. A Join of the
  // rail, of a row or of the Stream Deck stays until Leave.
  function join(tg, byPress) {
    if (!participating) { toast(t('PartOff'), true); return; }
    if (targetOff(tg)) { toast(targetOff(tg), true); return; }
    VC.ensureAudioCtx();
    if (joined && joined.key === targetKey(tg)) return;
    if (talk && talk.source === 'call') stopTalk();
    joined = { key: targetKey(tg), target: tg, muted: true, at: Date.now(), tail: !!byPress && !phone(), quietFrom: Date.now() };
    if (joined.tail) tailArm();
    selectTarget(tg);
    joinSync(); joinTalk(); updateDynamic();
  }
  function leave(quiet) {
    if (!joined) return;
    var j = joined;
    joined = null;
    if (talk && (talk.source === 'call' || talk.key === j.key) && !talk.target.announce) stopTalk();
    joinSync(); updateDynamic();
    if (quiet) toast(quiet, true);
  }
  // ---- the call of another page of this browser (CallMode.link): shown here, its buttons act on that page ----
  var link = window.CallMode.link({
    operator: function () { return opName || VC.storedName(); },
    get: function () {
      var j = joined ? { type: joined.target.type, id: joined.target.id || 0, muted: !!joined.muted, at: joined.at, ids: targetHeadsetIds(joined.target), place: targetLabel(joined.target), color: placeColor(joined.target) } : null;
      return { joined: j, talking: talk ? talk.key : '', talkIds: talk ? targetHeadsetIds(talk.target) : [] };
    },
    onCommand: function (c) {
      var tg = c.target || {};
      if (c.action === 'leave') { if (joined) leave(); return; }
      if (c.action === 'mute' || c.action === 'unmute') { if (joined && joined.muted !== (c.action === 'mute')) toggleMute(); return; }
      if (c.action === 'join' && joined && (tg.type === 'all' || tg.type === 'group' || tg.type === 'headset')) join({ type: tg.type, id: tg.type === 'all' ? 0 : (parseInt(tg.id, 10) || 0) });
    },
    onChange: function () { updateDynamic(); }
  });
  function other() { if (joined) return null; var r = link.remote(); return r && r.joined ? r.joined : null; }
  function otherTo(tg) { var o = other(); return !!(o && targetKey({ type: o.type, id: o.id }) === targetKey(tg)); }
  // The call (of this page or another one) that covers headset -HeadsetId through everybody or a group, or null.
  function coveringCall(id) {
    var j = joined ? { type: joined.target.type, ids: targetHeadsetIds(joined.target), place: targetLabel(joined.target), muted: joined.muted, at: joined.at } : other();
    return j && j.type !== 'headset' && (j.ids || []).indexOf(id) >= 0 ? j : null;
  }
  // A Join / Leave / Mute press: on the call of another page when it has one, else here.
  function pressJoin(tg) {
    if (tg.type === 'headset' && coveringCall(tg.id)) { if (joined) leave(); else link.send({ action: 'leave' }); return; }
    if (joinedTo(tg)) leave();
    else if (otherTo(tg)) link.send({ action: 'leave' });
    else if (other()) link.send({ action: 'join', target: { type: tg.type, id: tg.id || 0 } });
    else join(tg);
  }
  function pressMute() {
    if (joined) { toggleMute(); return; }
    var o = other();
    if (o) link.send({ action: o.muted ? 'unmute' : 'mute' });
  }
  function toggleMute() {
    if (!joined) return;
    joined.muted = !joined.muted;
    joinTalk(); updateDynamic();
  }
  // The talk of a joined place ended without this page (Stop all elsewhere, the server dropped it): stay in, muted.
  var lastTalk = null;
  function joinTalkChanged() {
    if (lastTalk && lastTalk.target.announce && (!talk || talk !== lastTalk)) announceEnd(lastTalk.target);   // the roger beep
    if (lastTalk && lastTalk.source === 'pcall' && !talk && priv && priv.call && !privCallMuted()) { var pid = priv.id; setTimeout(function () { privateUp({ id: pid }, true); }, 0); }
    if (lastTalk && !talk && joined && phone() && !joined.muted) {
      if (lastTalk.source === 'call' && joined.key === lastTalk.key) joined.muted = true;
      else if (lastTalk.target.announce) setTimeout(joinTalk, 0);    // the call goes on after an announcement
    }
    lastTalk = talk;
  }
  function callHearStart(tg, ids) {
    var missing = ids.filter(function (id) { return !(listens[id] && listens[id].want) && !conferenceOf(id); });
    missing.forEach(function (id) { if (joinHear.ids.indexOf(id) < 0) joinHear.ids.push(id); });
    if (!missing.length) return;
    joinHear.tryAt = Date.now();
    if (tg.type === 'headset') toggleListen(tg.id);
    else if (!listenTargets[targetKey(tg)]) toggleListenTarget(tg);
  }
  function callHearStop(call, keep) {
    var ids = call.ids.filter(function (id) { return keep.indexOf(id) < 0 && listens[id]; });
    if (call.key && listenTargets[call.key] !== 'busy') delete listenTargets[call.key];
    var off = ids.filter(function (id) { return !listens[id].pendingStart; });
    ids.forEach(listenStopLocal);
    // A moment later, so that a new join of the same headset keeps its Listen.
    if (off.length) setTimeout(function () {
      off = off.filter(function (id) { if (!listens[id]) return true; if (joinHear && joinHear.ids.indexOf(id) < 0) joinHear.ids.push(id); return false; });
      if (off.length) api('POST', '/api/voice/listen', { headsetIds: off, on: false, ifUnused: true }, 30000).catch(function () {});
    }, 400);
  }
  // The stream of a joined headset ended (its app or capture restarted): ask for it again.
  function callHearAgain(hid) {
    if (!joinHear || joinHear.ids.indexOf(hid) < 0 || Date.now() - (joinHear.retryAt || 0) < 8000) return false;
    joinHear.retryAt = Date.now();
    toggleListen(hid);
    return true;
  }

  // ---- conference: the players of a section hear each other ----------------------------------------
  // The server mixes it (voice_conference.ps1); this page switches it, shows who speaks and plays what the operators
  // hear (conf/<key>/ops) like a Listen, with the same echo and loop protection. key: 'all' or 'g<group id>'.
  var confHear = {};          // key -> true | false once chosen here; absent = the default below
  var confBusy = {}, confNudged = 0;
  function listenedHeadsets() { return Object.keys(listens).filter(function (k) { return k > 0; }).map(Number); }
  function conference(key) { return serverState.conferences.filter(function (c) { return c.key === key; })[0]; }
  // The entry {id, state, speaking} of a headset in the conference it takes part in now.
  function conferenceOf(hid) {
    var hit = null;
    serverState.conferences.forEach(function (c) { if (!c.waiting) c.headsets.forEach(function (h) { if (h.id === hid && ['ok', 'joining', 'error'].indexOf(h.state) >= 0) hit = h; }); });
    return hit;
  }
  // An operator hears a conference while joined to its place (joinSync).
  function wantsConference(c) { return !c.waiting && confHear[c.key] === true; }
  function syncConferences() {
    var now = {};
    serverState.conferences.forEach(function (c) {
      if (!c.running || !wantsConference(c)) return;
      now[c.path] = true;
      if (!listens[c.path]) listenAttach(c.path, c.path);
    });
    Object.keys(listens).forEach(function (k) { if (!(k > 0) && !now[k]) listenStopLocal(k); });
  }
  function switchConference(key) {
    if (confBusy[key]) return;
    var on = !conference(key);
    VC.ensureAudioCtx();
    confBusy[key] = true;
    updateDynamic();
    api('POST', '/api/voice/conference', { type: key === 'all' ? 'all' : 'group', id: key === 'all' ? 0 : parseInt(key.slice(1), 10), on: on, operator: opName }, 10000).then(reportApi)
      .catch(function () { toast(t('ErrGeneric'), true); }).then(pollState).catch(function () {}).then(function () { delete confBusy[key]; updateDynamic(); });
  }
  // Somebody starts or stops speaking: the server writes it at once, read it at most twice a second.
  function confNudge() {
    if (!serverState.conferences.length || document.hidden || Date.now() - confNudged < 500) return;
    confNudged = Date.now();
    pollState().catch(function () {});
  }
  // ---- Call view: the team selector, the conference bar, the headset chips and the right rail -------------------
  // Everything acts on the team chosen at the top (everybody or one group; an operator limited to a group always has
  // that group). Join / Leave, Announce (once joined), Mute me (phone call) or Hold to talk (walkie-talkie) sit in the
  // rail; each connected headset of the team is a chip with its live voice bar and one round button: call it alone
  // (phone call, not joined), mute it for me (joined), hang up (in a call with it alone) or hold to talk to it (walkie).
  var ICON_MIC = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><rect x="9" y="2" width="6" height="12" rx="3"/><path d="M5 10v1a7 7 0 0 0 14 0v-1"/><line x1="12" y1="18" x2="12" y2="22"/><line class="strike" x1="3" y1="3" x2="21" y2="21"/></svg>';
  var ICON_PHONE = window.CallMode.ICON.phone, ICON_HANGUP = window.CallMode.ICON.hangup;
  function setText(el, s) { if (el && el.textContent !== s) el.textContent = s; }
  // The colour of the place of a call: its group, the group of a headset, else the "all" colour.
  function placeColor(tg) {
    if (tg.type === 'group') return teamColor(tg);
    if (tg.type === 'headset') { var gid = groupOfHeadset(tg.id); return gid ? teamColor({ type: 'group', id: gid }) : ALL_COLOR; }
    return ALL_COLOR;
  }
  function teamsList() {
    var list = [];
    if (!scopeId) list.push({ key: 'all', type: 'all', id: 0, name: t('AllTeam'), color: ALL_COLOR, ids: headsets.map(function (h) { return h.id; }) });
    groups.forEach(function (g) { if (!scopeId || g.id === scopeId) list.push({ key: String(g.id), type: 'group', id: g.id, name: g.name, color: g.color, ids: g.headsetIds }); });
    return list;
  }
  function renderTeams(tg) {
    var list = teamsList(), cur = tg.type === 'all' ? 'all' : String(tg.id);
    var sig = JSON.stringify([cur, list.map(function (x) { return [x.key, x.name, x.color, onlineIds(x.ids).length, x.ids.length]; })]);
    var sel = $('team-sel'), box = $('team-list');
    if (sel.getAttribute('data-sig') !== sig) {
      sel.innerHTML = list.map(function (x) { return '<option value="' + x.key + '">' + esc(x.name) + '</option>'; }).join('');
      sel.value = cur;
      sel.disabled = list.length < 2;
      sel.setAttribute('data-sig', sig);
      box.innerHTML = '<div class="tl-title">' + esc(t('TeamsTitle')) + '</div>' + list.map(function (x) {
        return '<button type="button" class="tl-item' + (x.key === cur ? ' on' : '') + '" data-team="' + x.key + '" style="--tc:' + esc(x.color) + ';--tf:' + textOn(x.color) + '" aria-pressed="' + (x.key === cur) + '">' +
          '<span class="sw"></span><span class="tl-name">' + esc(x.name) + '</span><span class="tl-n">' + onlineIds(x.ids).length + '</span></button>';
      }).join('');
    }
    var col = teamColor(tg);
    sel.style.background = col; sel.style.color = textOn(col); sel.style.borderColor = col; sel.parentNode.style.color = textOn(col);
    sel.parentNode.style.setProperty('--team', col);
    var cur1 = list.filter(function (x) { return x.key === cur; })[0];
    var tn = $('team-name'); if (tn && cur1 && tn.textContent !== cur1.name) tn.textContent = cur1.name;
  }
  function chipHtml(h, st) {
    var nm = esc(h.name), act;
    // Walkie-talkie: hold to talk to this headset alone. Phone call: tap to call it alone, tap again to hang up.
    // Both are a private talk on top of the current call (privateDown).
    var pc = phone(), onCallH = !!(priv && priv.call && priv.id === h.id);
    var cls = !pc ? 'walkie' : onCallH ? 'hang' : 'call', tip = !pc ? t('HoldHeadset', h.name) : onCallH ? t('HangUpHeadset', h.name) : t('CallHeadset', h.name);
    act = '<button type="button" class="ptt icon chipbtn ' + cls + '" data-private="1" data-target-type="headset" data-target-id="' + h.id + '" aria-pressed="' + onCallH + '" title="' + esc(tip) + '" aria-label="' + esc(tip) + '">' + (!pc ? window.CallMode.ICON.walkie : onCallH ? ICON_HANGUP : ICON_PHONE) + '</button>';
    return '<div class="chip" data-chip="' + h.id + '">' +
      '<span class="odot" data-odot="' + esc(toDisplayName(h.name)) + '" role="img" aria-label="' + esc(t('OnlineNo')) + '" title="' + esc(t('OnlineNo')) + '">' + ICON_WARN + '</span>' +
      '<div class="cmain"><span class="cname">' + nm + '</span><span class="csub"><span class="ctag" data-ctag="' + h.id + '"></span>' +
        '<span class="heard" data-heard="' + h.id + '" hidden></span>' +
        '<button type="button" class="listen" data-listen="' + h.id + '" aria-pressed="false" hidden><span data-ltext></span><span class="mic-path" data-micpath></span></button></span>' +
        '<span class="vbar" aria-hidden="true"><i data-meter="' + h.id + '"></i></span></div>' +
      act + '</div>';
  }
  function renderCall(force) {
    var tg = teamTarget(), key = targetKey(tg), now = Date.now();
    renderTeams(tg);
    var ids = tg.type === 'all' ? headsets.map(function (h) { return h.id; }).filter(inScope) : targetHeadsetIds(tg);
    var on = onlineIds(ids);
    setText($('team-count'), t('NConnected', on.length));
    var oth = !joined && otherTo(tg), jn = oth ? other() : joined, me = joinedTo(tg) || oth;
    var anyCall = joined || other();
    var ck = confKeyOf(tg), c = ck ? conference(ck) : null;
    // conference bar
    var card = $('call-card'), cc = teamColor(tg);
    card.classList.toggle('in', !!me);
    card.style.background = cc; card.style.borderColor = cc; card.style.color = textOn(cc);   // the team colour, like the Groups blocks
    // conference row: "In call m:ss" once joined, and one switch (on = the conference of this team runs)
    var ctl = $('conf-title');
    ctl.hidden = !me;
    if (me) setText(ctl, t('InCall', window.CallMode.duration(now - (jn.at || now))));
    var cb = $('chk-conf');
    cb.setAttribute('data-conf-switch', ck);
    cb.checked = !!c;
    cb.disabled = !participating || !!confBusy[ck] || (!ids.length && !c);
    $('lbl-conf').classList.toggle('busy', cb.disabled);
    $('lbl-conf').title = '';
    // operators of the place
    var ob = $('call-ops'), gid = tg.type === 'group' ? String(tg.id) : '0';
    if (ob.getAttribute('data-ops') !== gid) { ob.setAttribute('data-ops', gid); ob.removeAttribute('data-html'); renderOperators(); }
    // chips: connected headsets only (all of them until the first status read)
    var shown = onlineKnown ? on : ids;
    // the type of a call of this page is in joined.target; the call of another page carries it itself
    var callType = joined ? joined.target.type : anyCall ? anyCall.type : '';
    var alone = callType === 'headset' ? (joined ? joined.target.id : anyCall.id) : 0;
    var cover = anyCall && callType !== 'headset' ? (joined ? targetHeadsetIds(joined.target) : (anyCall.ids || [])) : [];
    var sig = [key, shown.join(','), phone(), alone, cover.join(','), participating, priv && priv.call ? priv.id : 0].join('|');
    var chips = $('chips');
    if ((force || chips.getAttribute('data-sig') !== sig) && !(heldBtn && chips.contains(heldBtn))) {
      var hs = shown.map(headsetById).filter(Boolean).sort(function (a, b) { return a.name.localeCompare(b.name, undefined, { numeric: true, sensitivity: 'base' }); });
      chips.innerHTML = hs.length ? hs.map(function (h) { return chipHtml(h, { alone: alone === h.id, incall: alone === h.id || cover.indexOf(h.id) >= 0 }); }).join('')
        : '<div class="empty">' + esc(ids.length ? t('NoHeadsetOnline') : (tg.type === 'group' ? t('PttEmptyGroup') : t('NoHeadsets'))) + '</div>';
      chips.setAttribute('data-sig', sig);
    }
    var chipEls = chips.querySelectorAll('[data-chip]');
    for (var i = 0; i < chipEls.length; i++) {
      var hid = parseInt(chipEls[i].getAttribute('data-chip'), 10), inc = alone === hid || cover.indexOf(hid) >= 0 || !!(priv && priv.id === hid);
      var hm = chipEls[i].querySelector('[data-hmute]'), inConf = !!conferenceOf(hid);
      chipEls[i].classList.toggle('incall', inc);
      chipEls[i].classList.toggle('hmuted', !!hmuted[hid]);
      if (hm) {
        hm.classList.toggle('on', !!hmuted[hid]);
        hm.setAttribute('aria-pressed', hmuted[hid] ? 'true' : 'false');
        hm.disabled = inConf && !hmuted[hid];
        var tip = inConf && !hmuted[hid] ? t('MuteHeadsetConf') : t(hmuted[hid] ? 'UnmuteHeadset' : 'MuteHeadset');
        if (hm.title !== tip) { hm.title = tip; hm.setAttribute('aria-label', tip); }
      }
      chipEls[i].querySelectorAll('button').forEach(function (b) { if (!participating && !b.classList.contains('listen')) b.disabled = true; });
      setText(chipEls[i].querySelector('[data-ctag]'), hmuted[hid] ? t('HeadsetMutedTag') : inc ? t('InCallTag') : '');
    }
    // right rail
    var why = targetOff(tg) || '';
    var rj = $('rail-join');
    rj.classList.toggle('leave', !!me);
    setText(rj.querySelector('span'), t(me ? 'Leave' : 'Join'));
    rj.disabled = !participating || (!me && (!!why || !ids.length));
    rj.title = why || t(me ? 'LeavePlace' : 'JoinPlace', targetLabel(tg));
    $('rail-hint').hidden = !!me;
    setText($('rail-hint'), participating ? t('JoinHint') : t('PartOff'));
    var ra = $('rail-announce'), rh = $('rail-hold');
    [ra, rh].forEach(function (b) { if (b !== heldBtn) { b.setAttribute('data-target-type', tg.type); b.setAttribute('data-target-id', String(tg.id || 0)); } });
    ra.hidden = !me && !(talk && talk.target.announce);
    $('rail-to').hidden = ra.hidden;
    setText($('rail-to'), t('AnnounceTo', targetLabel(tg), on.length));
    var rm = $('rail-mute');
    rm.hidden = !(phone() && me);
    // An announcement of this page always sends the microphone (its own talk, whatever Mute me says), so the button
    // shows it open while it lasts; the muted choice comes back at its end (lastTalk: a muted call stays muted).
    var shownMuted = !!(me && jn.muted) && !(talk && talk.target.announce);
    rm.classList.toggle('on', shownMuted);
    rm.setAttribute('aria-pressed', shownMuted ? 'true' : 'false');
    setText(rm.querySelector('span'), t(shownMuted ? 'UnmuteMe' : 'MuteMe'));
    rh.hidden = phone() || !me;   // walkie: Hold to talk only once joined
    $('rail-key').hidden = rh.hidden;
    setText($('rail-key'), t('HotkeyHint', window.VRHMHotkey.label(hotkeyValue())));
    if (!participating) { ra.disabled = true; rh.disabled = true; rm.disabled = true; } else rm.disabled = false;
    // the Talk tab of the top bar takes the colour of the place of my call
    var tc = joined ? placeColor(joined.target) : '';
    if (window.TopBar && window.TopBar.setTalkColor) window.TopBar.setTalkColor(tc);
  }
  // ---- operators: who talks to whom --------------------------------------------------------------
  // An operator is in exactly one place: the global section (talks to and hears everyone) or one group. The server
  // applies it on every talk and listen start. Each place shows the connected operators as chips; dragging a chip
  // (or Left / Right on it) moves that operator. From a group, the other places only show their operators.
  var scopeId = 0, scopeSeen = false, registry = [];
  function myDevice() { return lsGet('vrhm-talk-device') || ''; }
  function inScope(hid) {
    if (!scopeId) return true;
    var g = groupById(scopeId);
    return !!g && g.headsetIds.indexOf(hid) >= 0;
  }
  function scopeName() { var g = groupById(scopeId); return g ? g.name : t('ScopeEveryone'); }
  function applyRegistry(list) {
    var me = null;
    registry = list;
    list.forEach(function (o) { if (o.device === myDevice()) me = o; });
    var next = me ? (me.scopeId || 0) : 0;
    if (next !== scopeId) {
      scopeId = next;
      if (scopeId) {
        if (talk) stopTalk();
        listenedHeadsets().forEach(function (id) { if (!inScope(id)) listenStopLocal(id); });
        listenTargets = {};
      }
      selected = scopeId ? { type: 'group', id: scopeId } : { type: 'all', id: 0 };
      renderAll(true);
      if (scopeSeen || scopeId) toast(t('ScopeChanged', scopeName()));
    }
    scopeSeen = true;
    renderScopeBanner();
    renderOperators();
  }
  // An operator placed in a group sees and reaches only that group: say so at the top, with the way back.
  function renderScopeBanner() {
    var el = $('ban-scope');
    if (!el) return;
    el.hidden = !scopeId;
    if (scopeId) $('ban-scope-text').textContent = t('ScopeBanner', scopeName());
  }
  var ICON_OPERATOR = '<svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" aria-hidden="true"><circle cx="12" cy="8" r="4"/><path d="M4 21c0-4 3.6-6 8-6s8 2 8 6"/></svg>';
  function renderOperators() {
    if (drag) return;                                  // a chip is held: drawn again when it is released
    var boxes = document.querySelectorAll('[data-ops]'), talking = {};
    (serverState.operators || []).forEach(function (o) { talking[o.path] = true; });
    for (var i = 0; i < boxes.length; i++) {
      var gid = parseInt(boxes[i].getAttribute('data-ops'), 10), inGroups = boxes[i].hasAttribute('data-ops-short');
      var here = registry.filter(function (o) { return (o.scopeId || 0) === gid && (o.connected || o.device === myDevice() || talking[o.path]); })
        .sort(function (x, y) { return x.name.localeCompare(y.name, undefined, { numeric: true, sensitivity: 'base' }); });
      var html = here.length ? here.map(function (o) {
        var mine = o.device === myDevice(), label = o.name + (mine ? ' (' + t('ScopeYou') + ')' : '');
        return '<button type="button" class="opchip' + (mine ? ' me' : '') + (talking[o.path] ? ' air' : '') + '" data-opgrip="' + esc(o.device) + '" data-gid="' + gid + '">' +
          (inGroups ? ICON_GRIP : '') + ICON_OPERATOR + '<span>' + esc(label) + '</span></button>';
      }).join('') : (inGroups ? '<span class="none">' + esc(t('NoOperator')) + '</span>' : '');
      if (boxes[i].getAttribute('data-html') === html) continue;
      var held = document.activeElement && boxes[i].contains(document.activeElement) ? document.activeElement.getAttribute('data-opgrip') : '';
      boxes[i].innerHTML = html;
      boxes[i].setAttribute('data-html', html);
      if (held) focusOperator(held);
    }
  }
  function focusOperator(device) { var el = document.querySelector('[data-opgrip="' + device + '"]'); if (el) el.focus(); }
  function moveOperator(device, gid, keepFocus) {
    var o = registry.filter(function (x) { return x.device === device; })[0];
    if (!o || (o.scopeId || 0) === gid) return;
    api('POST', '/api/voice/operator/scope', { by: myDevice(), device: device, groupId: gid }, 8000).then(function (r) {
      reportApi(r);
      return pollState();
    }).then(function () { if (keepFocus) focusOperator(device); }).catch(function () { toast(t('ErrGeneric'), true); });
  }
  document.addEventListener('keydown', function (e) {
    var chip = e.target.closest && e.target.closest('[data-opgrip]');
    if (!chip || (e.key !== 'ArrowLeft' && e.key !== 'ArrowRight')) return;
    e.preventDefault();
    var places = [0].concat(groups.map(function (g) { return g.id; }));
    var at = places.indexOf(parseInt(chip.getAttribute('data-gid'), 10)) + (e.key === 'ArrowLeft' ? -1 : 1);
    if (at >= 0 && at < places.length) moveOperator(chip.getAttribute('data-opgrip'), places[at], true);
  });

  function serverListenFor(hid) {
    var a = serverState.listens || [];
    for (var i = 0; i < a.length; i++) if (a[i].headsetId === hid) return a[i];
    return null;
  }

  // Level meters: one animation loop while a local listen is playing.
  var metersOn = false, meterLast = 0;
  function startMeters() {
    if (metersOn) return;
    metersOn = true;
    requestAnimationFrame(meterFrame);
  }
  function meterFrame(ts) {
    var any = false;
    if (ts - meterLast >= 50) {
      meterLast = ts;
      Object.keys(listens).forEach(function (k) {
        var l = listens[k];
        var level = 0;
        if (l.analyser && l.buf) {
          any = true;
          l.analyser.getByteTimeDomainData(l.buf);
          var sum = 0;
          for (var i = 0; i < l.buf.length; i++) { var v = (l.buf[i] - 128) / 128; sum += v * v; }
          var rms = Math.sqrt(sum / l.buf.length);
          level = Math.min(1, rms * 4);
          if (level >= ANSWER_VOICE_LEVEL) l.voiceAt = Date.now();
        } else if (l.want) any = true;
        var els = document.querySelectorAll('[data-meter="' + k + '"]');
        for (var j = 0; j < els.length; j++) els[j].style.width = Math.round(level * 100) + '%';
      });
    } else {
      any = Object.keys(listens).length > 0;
    }
    if (any) requestAnimationFrame(meterFrame); else metersOn = false;
  }

  // ---- groups editor: model operations ---------------------------------------------------------
  function enqueue(fn) {
    mutChain = mutChain.then(fn).catch(function () {});
    return mutChain;
  }
  function reportApi(r) {
    var d = (r && r.data) || {};
    if (!r || !r.ok || d.ok === false) { toast(d.error || t('ErrGeneric'), true); return false; }
    return true;
  }

  function loadGroups() {
    return api('GET', '/api/voice/groups', undefined, 8000).then(function (r) {
      if (!r.ok || !r.data || !Array.isArray(r.data.groups)) return;
      groups = r.data.groups.map(function (g) {
        return { id: g.id, name: g.name, color: g.color || '#3b82f6', sortOrder: g.sortOrder, headsetIds: (g.headsetIds || []).map(Number) };
      });
      renderAll();
    });
  }
  function loadHeadsets() {
    return api('GET', '/api/headsets', undefined, 8000).then(function (r) {
      if (!r.ok || !Array.isArray(r.data)) return;
      headsets = r.data.map(function (h) { return { id: parseInt(h.ID, 10), name: String(h.Name || ('#' + h.ID)) }; })
        .sort(function (a, b) { return a.name.localeCompare(b.name, undefined, { numeric: true, sensitivity: 'base' }); });
      renderAll();
    });
  }
  function loadOnline() {
    return api('GET', '/api/headsets-status', undefined, 8000).then(function (r) {
      var m = {}, w = {};
      if (r.ok && Array.isArray(r.data)) r.data.forEach(function (x) {
        if (!x || !x.display_name || !x.adb) return;
        m[x.display_name] = true;
        if (x.ptt_issue) w[x.display_name] = String(x.ptt_issue_text || x.ptt_issue);
      });
      if (r.ok && Array.isArray(r.data)) onlineKnown = true;
      online = m; talkIssue = w;
      updateDynamic();
    });
  }

  // One queue entry: the membership calls (in order, stopping at the first failure) then the reload, so no other
  // write or reload can slip in between and overwrite the optimistic state with stale data.
  function applyMemberOps(hid, ops) {
    return enqueue(function () {
      var p = Promise.resolve(true);
      ops.forEach(function (o) {
        p = p.then(function (ok) {
          if (ok === false) return false;
          return api('POST', '/api/voice/groups/member', { groupId: o[0], headsetId: hid, action: o[1] }, 8000).then(reportApi);
        });
      });
      return p.then(function () { return loadGroups(); });
    });
  }

  // Moves a headset tile. A headset is in one group at most: 'add' on the server also takes it out of its old group.
  // from = 0 for the pool. dest = {kind:'pool'} or {kind:'group', gid}.
  function dropHeadset(hid, from, dest) {
    var ops = [];
    if (dest.kind === 'pool') {
      groups.forEach(function (g) { if (g.headsetIds.indexOf(hid) >= 0) ops.push([g.id, 'remove']); });
      if (!ops.length) return;
    } else {
      if (dest.gid === from) return;
      if (!groupById(dest.gid)) return;
      ops.push([dest.gid, 'add']);
    }
    moveLocal(hid, dest.kind === 'pool' ? 0 : dest.gid);
    renderAll();
    applyMemberOps(hid, ops);
  }
  // Optimistic local state: the headset only in group gid (0 = in none).
  function moveLocal(hid, gid) {
    groups.forEach(function (g) {
      var i = g.headsetIds.indexOf(hid);
      if (g.id === gid && i < 0) g.headsetIds.push(hid);
      if (g.id !== gid && i >= 0) g.headsetIds.splice(i, 1);
    });
  }

  function createGroup() {
    var n = 1;
    var used = {};
    groups.forEach(function (g) { used[g.name.toLowerCase()] = true; });
    while (used[t('NewGroupName', n).toLowerCase()]) n++;
    var name = t('NewGroupName', n);
    var color = palette[groups.length % palette.length];
    enqueue(function () {
      return api('POST', '/api/voice/groups', { name: name, color: color }, 8000).then(function (r) {
        if (!reportApi(r)) return null;
        return loadGroups().then(function () { editingGroup = r.data.id; renderAll(true); focusEdit(); });
      });
    });
  }
  function saveGroup(id, fields) {
    var body = { id: id };
    Object.keys(fields).forEach(function (k) { body[k] = fields[k]; });
    var g = groupById(id);
    if (g) { if (fields.color) g.color = fields.color; }
    enqueue(function () {
      return api('POST', '/api/voice/groups', body, 8000).then(function (r) { reportApi(r); return loadGroups(); });
    });
  }
  function deleteGroup(id) {
    var g = groupById(id);
    if (!g) return;
    if (!window.confirm(t('ConfirmDelete', g.name))) return;
    if (talk && talk.key === 'group:' + id) stopTalk();
    enqueue(function () {
      return api('POST', '/api/voice/groups/delete', { id: id }, 8000).then(function (r) { reportApi(r); return loadGroups(); });
    });
  }
  function focusEdit() {
    var el = document.querySelector('.gname-edit');
    if (el) { el.focus(); el.select(); }
  }

  // ---- rendering --------------------------------------------------------------------------------
  var ICON_WARN = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M12 3.5 2.5 20h19z"/><path d="M12 10v4.5"/><path d="M12 17.3v.1"/></svg>';
  var ICON_GRIP = '<svg class="gicon" width="14" height="14" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><circle cx="9" cy="6" r="1.7"/><circle cx="15" cy="6" r="1.7"/><circle cx="9" cy="12" r="1.7"/><circle cx="15" cy="12" r="1.7"/><circle cx="9" cy="18" r="1.7"/><circle cx="15" cy="18" r="1.7"/></svg>';

  function uiBusy() {
    return !!(drag && drag.active) || holdPointer || editingGroup || openMenu || (talk && talk.source === 'pointer');
  }

  // One headset row of the Groups view: grip (drag to another team), online dot, name, "Own levels" switch (shows its
  // Speaker / Mic sliders; off = it follows its team again) and the menu (team, Talk on this headset).
  function tileHtml(h, gid, gcolor) {
    var nm = esc(h.name);
    return '<div class="tile" data-hid="' + h.id + '" data-gid="' + gid + '"' + (gcolor ? ' style="--tcolor:' + esc(gcolor) + '"' : '') + '>' +
      '<div class="tile-top">' +
        '<div class="grip" data-grip><span class="gh">' + ICON_GRIP + '</span>' +
          '<span class="odot" data-odot="' + esc(toDisplayName(h.name)) + '" role="img" aria-label="' + esc(t('OnlineNo')) + '" title="' + esc(t('OnlineNo')) + '">' + ICON_WARN + '</span>' +
          '<span class="hname">' + nm + '</span></div>' +
        '<label class="own" title="' + esc(t('LevelResetTip')) + '"><span>' + esc(t('LevelOwn')) + '</span><input type="checkbox" role="switch" data-own="' + h.id + '"><i class="sw"></i></label>' +
        '<button type="button" class="icon-btn" data-menu aria-haspopup="true" aria-expanded="false" aria-label="' + esc(t('TileMenu')) + ': ' + nm + '" title="' + esc(t('TileMenu')) + '">&#8942;</button>' +
      '</div>' +
      '<div class="tile-levels" data-tlevels="' + h.id + '" hidden></div>' +
    '</div>';
  }

  function opsHtml(gid) {
    return '<div class="ops"><div class="ops-list" data-ops="' + gid + '" data-ops-short></div></div>';
  }

  function renderAll(force) {
    if (!force && uiBusy()) { pendingRender = true; return; }
    pendingRender = false;
    var assigned = {};
    groups.forEach(function (g) { g.headsetIds.forEach(function (id) { assigned[id] = true; }); });

    var scoped = !!scopeId;
    document.body.classList.toggle('scoped', scoped);   // hides what a limited operator cannot use
    var sortByName = function (a, b) { return a.name.localeCompare(b.name, undefined, { numeric: true, sensitivity: 'base' }); };
    var html = '';
    groups.forEach(function (g) {
      var members = g.headsetIds.map(headsetById).filter(Boolean).sort(sortByName);
      var gn = esc(g.name), fg = textOn(g.color);
      html += '<section class="block' + (scoped && g.id !== scopeId ? ' other' : '') + '" data-drop="group" data-gid="' + g.id + '" style="--gcolor:' + esc(g.color) + ';--gfg:' + fg + '" aria-label="' + gn + '">' +
        '<div class="block-head">' +
          (editingGroup === g.id
            ? '<input type="text" class="gname-edit" maxlength="40" value="' + gn + '" data-gedit="' + g.id + '" aria-label="' + esc(t('Rename')) + '">'
            : '<span class="gname">' + gn + '</span>') +
          '<span class="gcount">' + onlineIds(g.headsetIds).length + '/' + g.headsetIds.length + '</span>' +
          '<button type="button" class="icon-btn gmenu" data-gmenu="' + g.id + '" aria-haspopup="true" aria-expanded="false" aria-label="' + esc(t('TeamMenu')) + ': ' + gn + '" title="' + esc(t('TeamMenu')) + '">&#8943;</button>' +
        '</div>' +
        opsHtml(g.id) +
        '<div class="glevels"><div class="glv-title">' + esc(t('TeamLevels')) + '</div><div class="levels" data-glevels="' + g.id + '"></div></div>' +
        '<div class="tiles">' + (members.length ? members.map(function (h) { return tileHtml(h, g.id, g.color); }).join('') : '<div class="empty">' + esc(t('BlockEmpty')) + '</div>') + '</div>' +
      '</section>';
    });
    $('blocks').innerHTML = html;

    var pool = headsets.filter(function (h) { return !assigned[h.id]; }).sort(sortByName);
    $('pool-tiles').innerHTML = pool.length ? pool.map(function (h) { return tileHtml(h, 0, ''); }).join('')
      : '<div class="empty">' + esc(headsets.length ? t('PoolEmpty') : t('NoHeadsets')) + '</div>';
    $('chips').removeAttribute('data-sig');
    $('team-sel').removeAttribute('data-sig');
    renderOperators();
    updateDynamic();
  }

  // In-place update of everything that changes without a rebuild (talk state, selection, listens, online dots).
  function isMe(o) { return o.voicePath === voice.path(); }
  function remoteOps() { return (serverState.operators || []).filter(function (o) { return !isMe(o); }); }

  // Instant press (ADR-0056): the voice path is kept ready on every headset this page can talk to now (online, push
  // to talk on, in the operator's place), so a press is heard at once.
  function readySync() {
    if (!onlineKnown || !opName || !participating) { voice.ready([]); return; }
    voice.ready(headsets.filter(function (h) { return !headsetOffline(h.id) && !serverState.off[h.id] && inScope(h.id); }).map(function (h) { return h.id; }));
  }
  function updateDynamic() {
    readySync();
    link.publish();
    renderLevels();
    renderCall(false);                                 // chips first: the loops below update them
    // The operator name cannot change while talking.
    var nameLock = !!talk;
    var nameEl = $('op-name');
    if (nameEl.disabled !== nameLock) nameEl.disabled = nameLock;
    $('op-dice').disabled = nameLock;
    var talkKey = talk ? talk.key : '';
    var selKey = targetKey(selected);
    var ops = serverState.operators || [];
    var talkingHeadsets = {};
    ops.forEach(function (o) { if (isMe(o)) return; (o.headsetIds || []).forEach(function (id) { talkingHeadsets[id] = true; }); });

    var btns = document.querySelectorAll('.ptt');
    for (var i = 0; i < btns.length; i++) {
      var b = btns[i];
      var tg = targetOfButton(b);
      var key = targetKey(tg);
      var mine = key === talkKey;
      var remote = false;
      if (!mine) {
        for (var k = 0; k < ops.length; k++) {
          var o = ops[k];
          if (isMe(o)) continue;
          if (tg.announce) { if (o.announce) remote = true; }
          else if (tg.type === 'all') { if (o.targetType === 'all' && !o.announce) remote = true; }
          else if (tg.type === 'group') {
            var g = groupById(tg.id);
            if ((o.targetType === 'group' && o.targetId === tg.id) || (g && g.headsetIds.length && g.headsetIds.every(function (id) { return (o.headsetIds || []).indexOf(id) >= 0; }))) remote = true;
          } else if ((o.headsetIds || []).indexOf(tg.id) >= 0) remote = true;
        }
      }
      b.classList.toggle('talking', mine);
      b.classList.toggle('talking-remote', remote);
      b.classList.toggle('selected', key === selKey);
      b.setAttribute('aria-pressed', mine || (tg.private && priv && priv.call && priv.id === tg.id) ? 'true' : 'false');
      var horn = tg.announce && !mine && annPending && targetKey(annPending.target) === key;
      b.classList.toggle('horn', !!horn);
      var label = tg.announce ? t(mine ? 'AnnounceOn' : horn ? 'AnnounceHorn' : 'Announce') : t(mine ? 'HoldTalking' : 'HoldToTalk');
      var why = targetOff(tg);
      var empty = tg.type === 'group' && !(groupById(tg.id) && groupById(tg.id).headsetIds.length);
      // Never disable the button of the running talk: its release must still be seen.
      b.disabled = !mine && (empty || !!why || !participating);
      if (b.classList.contains('icon')) continue;   // chip button: icon only, its title names the headset
      b.title = empty ? t('PttEmptyGroup') : why || '';
      var bl = b.querySelector('span') || b;
      if (bl.textContent !== label) bl.textContent = label;
    }

    var blocks = document.querySelectorAll('.block');
    for (var bi = 0; bi < blocks.length; bi++) {
      blocks[bi].classList.toggle('selected', selected.type === 'group' && String(selected.id) === blocks[bi].getAttribute('data-gid'));
    }
    var tiles = document.querySelectorAll('.tile, .chip');
    for (var ti = 0; ti < tiles.length; ti++) {
      var hid = parseInt(tiles[ti].getAttribute('data-hid') || tiles[ti].getAttribute('data-chip'), 10);
      tiles[ti].classList.toggle('talking-remote', !!talkingHeadsets[hid]);
      var inConf = conferenceOf(hid);
      tiles[ti].classList.toggle('speaking', !!(inConf && inConf.speaking));
      tiles[ti].classList.toggle('offline', headsetOffline(hid));
      var dot = tiles[ti].querySelector('[data-odot]');
      if (dot) {
        var dn = dot.getAttribute('data-odot'), on = !!online[dn], why = talkIssue[dn] || '';
        dot.classList.toggle('on', on && !why);
        dot.classList.toggle('warn', !!why);
        var tip = why || (on ? t('OnlineYes') : t('OnlineNo'));
        if (dot.title !== tip) { dot.title = tip; dot.setAttribute('aria-label', tip); }
      }
    }

    var mts = document.querySelectorAll('[data-meter]');
    for (var mi = 0; mi < mts.length; mi++) { if (!listens[mts[mi].getAttribute('data-meter')]) mts[mi].style.width = '0'; }
    var lbs = document.querySelectorAll('[data-listen]');
    for (var li = 0; li < lbs.length; li++) {
      var id2 = parseInt(lbs[li].getAttribute('data-listen'), 10);
      var l = listens[id2];
      var srv = serverListenFor(id2);
      var cls = 'listen', txt = t('Listen'), pressed = 'false';
      if (l && l.want) {
        pressed = 'true';
        if (l.pendingStart || l.status === 'starting') { cls += ' busy'; txt = t('ListenStarting'); }
        else { cls += ' on'; txt = l.blocked ? t('ListenTap') : (l.nearPc ? t('ListenNear') : (l.nearDb ? t('HeardReduced', l.nearDb) : t('ListenOn'))); if (l.nearPc || l.nearDb) cls += ' near'; }
      } else if (srv) { cls += ' remote'; txt = t('ListenRemote'); }
      lbs[li].className = cls;
      lbs[li].hidden = !(l && l.want && (l.blocked || l.nearPc || l.nearDb));   // shown only when it needs a tap or is turned down
      var confNow = !!conferenceOf(id2);
      if (lbs[li].disabled !== confNow) { lbs[li].disabled = confNow; lbs[li].title = confNow ? t('ListenInConference') : ''; }
      lbs[li].setAttribute('aria-pressed', pressed);
      var tx = lbs[li].querySelector('[data-ltext]');
      if (tx) tx.title = (l && l.nearPc) ? t('ListenNearTip') + ' ' + t('ListenNearTap') : (l && l.nearDb) ? t('ListenNearTip') : '';
      if (tx && tx.textContent !== txt) tx.textContent = txt;
      // which way the sound takes: the headset app, or scrcpy (and why not the app)
      var mp = lbs[li].querySelector('[data-micpath]'), way = srv && srv.state === 'active' ? srv.source : '';
      var mtxt = way === 'companion' ? 'VRHM app' : (way || '');
      if (mp && mp.textContent !== mtxt) {
        mp.textContent = mtxt;
        lbs[li].title = way ? t(way === 'companion' ? 'MicPathApp' : 'MicPathScrcpy') + (srv.fallback ? ': ' + srv.fallback : '') : '';
      }
    }
    var lts = document.querySelectorAll('[data-listen-target]');
    for (var lt = 0; lt < lts.length; lt++) {
      var ltg = { type: lts[lt].getAttribute('data-listen-target'), id: parseInt(lts[lt].getAttribute('data-listen-id'), 10) || 0 };
      var lkey = targetKey(ltg), lst = listenTargets[lkey], lnum = listenedIn(ltg).length;
      if (lst === true && !lnum) { delete listenTargets[lkey]; lst = false; }
      var ltxt = lst === 'busy' ? t('ListenStarting') : (lst ? t('ListenTargetOn', lnum) : (ltg.type === 'all' ? t('ListenAll') : t('ListenGroup', (groupById(ltg.id) || {}).name || '?')));
      lts[lt].classList.toggle('on', lst === true);
      lts[lt].classList.toggle('busy', lst === 'busy');
      lts[lt].setAttribute('aria-pressed', lst ? 'true' : 'false');
      var ltx = lts[lt].querySelector('[data-ltext]');
      if (ltx.textContent !== ltxt) ltx.textContent = ltxt;
    }
    renderStatus();
    renderDelivery();
  }

  function fmtElapsed(s) {
    s = Math.max(0, parseInt(s, 10) || 0);
    var m = Math.floor(s / 60), r = s % 60;
    return m + ':' + (r < 10 ? '0' : '') + r;
  }

  function renderStatus() {
    var parts = [];
    var ops = serverState.operators || [];
    var meSeen = false;
    ops.forEach(function (o) {
      var me = isMe(o);
      if (me) { meSeen = true; return; }   // my own talk shows on the rail
      parts.push('<span class="op' + (me ? ' me' : '') + '"><i class="rec" aria-hidden="true"></i>' +
        esc(me ? t('StatusYouTalking', o.targetName || '?') : t('StatusTalking', o.operator, o.targetName || '?')) + ' (' + fmtElapsed(o.elapsedSec) + ')</span>');
    });
    if (netError) parts.push('<span class="net">' + esc(t('StatusServerDown')) + '</span>');
    var html = parts.join('');
    var el = $('status');
    if (el.getAttribute('data-html') !== html) { el.innerHTML = html; el.setAttribute('data-html', html); }
    el.hidden = !html;   // no status text when nobody talks or listens
  }

  function updateBanners() {
    // Another operator announces: everything else is dimmed under a full overlay (mine shows on my Announce button).
    var ann = (serverState.operators || []).filter(function (o) { return o.announce && !isMe(o); })[0];
    $('ann-over').hidden = !ann;
    $('ban-announce').hidden = true;
    if (ann) {
      setText($('ann-title'), t('AnnouncingTitle', ann.operator));
      setText($('ann-sub'), t('AnnouncingSub', ann.targetName || '?', fmtElapsed(ann.elapsedSec)));
    }
    $('ban-nomic').hidden = VC.micAvailable();
    var disabled = (serverState.enabled === false) || (cfg.settings && cfg.settings.enabled === false);
    $('ban-disabled').hidden = !disabled;
    // Talk switched off for the whole application: the server already ended every communication; this page lets go too.
    if (disabled && !wasDisabled && participating && (joined || talk || Object.keys(listens).length)) goOffAir(false);
    wasDisabled = disabled;
    $('ban-mediamtx').hidden = cfg.mediamtxEnabled !== false;
  }

  // ---- state poll -------------------------------------------------------------------------------
  function pollState() {
    return api('GET', '/api/voice/state', undefined, 4000).then(function (r) {
      if (!r.ok || !r.data || r.data.ok === false) throw new Error('state');
      netError = false;
      var off = {};
      (r.data.offHeadsetIds || []).forEach(function (id) { off[id] = true; });
      var confBefore = serverState.conferences.map(function (c) { return c.key; });
      if (VC.setHush(r.data.hushedIds)) Object.keys(listens).forEach(function (k) { listenSetMute(k, listens[k]); });
      serverState = { enabled: r.data.enabled !== false, operators: r.data.operators || [], listens: r.data.listens || [], conferences: r.data.conferences || [], off: off, levels: levelsKeep(r.data.levels) };
      if (r.data.maxTalkSec > 0) maxTalkSec = r.data.maxTalkSec;
      // a local listen whose server side ended (headset gone, scrcpy died, other operator stopped it)
      listenedHeadsets().forEach(function (k) {
        var l = listens[k];
        if (!l.want || l.pendingStart) return;
        if (serverListenFor(k)) { l.missing = 0; return; }
        if (conferenceOf(k)) { listenStopLocal(k); return; }      // heard in its conference now
        // The headset app died: start again, the server then takes scrcpy.
        if ((r.data.lostListens || []).indexOf(k) >= 0) { listenStopLocal(k); toggleListen(k); return; }
        l.missing = (l.missing || 0) + 1;
        if (l.missing >= 3) {
          var h = headsetById(k);
          delete privOwned[k];
          listenStopLocal(k);
          if (callHearAgain(k)) return;
          toast(t('ListenLost', h ? h.name : ('#' + k)), true);
        }
      });
      noteOtherTalks();
      updateBanners();
      applyRegistry(r.data.registry || []);
      // Stop conference takes everybody out of it.
      if (joined) {
        var jk = confKeyOf(joined.target);
        if (jk && confBefore.indexOf(jk) >= 0 && !conference(jk)) { playSoundLocal(cfg.settings.conferenceStopSound); leave(t('ConfStoppedLeft')); }
        else if (jk && confBefore.indexOf(jk) < 0 && conference(jk) && confSeen) playSoundLocal(cfg.settings.conferenceStartSound);
      }
      confSeen = true;
      joinSync();
      updateDynamic();
    }, function (err) { netError = true; renderStatus(); throw err; });
  }

  // ---- drag and drop (Pointer Events: mouse, touch, pen) -----------------------------------------
  var DRAG_THRESHOLD = 6;
  var drag = null;
  var scrollTimer = 0;

  function dropElAt(x, y) {
    var el = document.elementFromPoint(x, y);
    var zone = el && el.closest ? el.closest('[data-drop]') : null;
    if (!zone || zone.getAttribute('data-drop') === (drag && drag.device ? 'pool' : 'global')) return null;   // headsets never go to the global section, operators never to the pool
    return zone;
  }
  function setDropHighlight(el) {
    var cur = document.querySelectorAll('.drop-over');
    for (var i = 0; i < cur.length; i++) if (cur[i] !== el) cur[i].classList.remove('drop-over');
    if (el) el.classList.add('drop-over');
  }
  function endDrag() {
    if (!drag) return;
    clearTimeout(drag.timer);
    clearInterval(scrollTimer); scrollTimer = 0;
    if (drag.ghost && drag.ghost.parentNode) drag.ghost.parentNode.removeChild(drag.ghost);
    if (drag.tile) drag.tile.classList.remove('dragging-src');
    if (drag.grip) { try { drag.grip.releasePointerCapture(drag.pid); } catch (e) {} }
    setDropHighlight(null);
    drag = null;
    if (pendingRender) renderAll(); else renderOperators();
  }
  function cancelDrag() { endDrag(); }

  document.addEventListener('pointerdown', function (e) {
    var grip = e.target.closest && e.target.closest('[data-grip], [data-opgrip]');
    if (!grip || drag) return;
    if (e.pointerType === 'mouse' && e.button !== 0) return;
    var device = grip.getAttribute('data-opgrip');
    if (device) {
      drag = { device: device, x: e.clientX, y: e.clientY, lastY: e.clientY, pid: e.pointerId, active: false, tile: grip, grip: grip, name: grip.textContent, timer: 0, ghost: null };
      try { grip.setPointerCapture(e.pointerId); } catch (x) {}
      return;
    }
    var tile = grip.closest('.tile');
    var h = headsetById(parseInt(tile.getAttribute('data-hid'), 10));
    drag = { id: parseInt(tile.getAttribute('data-hid'), 10), from: parseInt(tile.getAttribute('data-gid'), 10) || 0,
             x: e.clientX, y: e.clientY, lastY: e.clientY, pid: e.pointerId, type: e.pointerType, active: false,
             tile: tile, grip: grip, name: h ? h.name : '', timer: 0, ghost: null };
    try { grip.setPointerCapture(e.pointerId); } catch (x) {}
  });

  document.addEventListener('pointermove', function (e) {
    if (!drag || e.pointerId !== drag.pid) return;
    if (!drag.active) {
      if (Math.abs(e.clientX - drag.x) + Math.abs(e.clientY - drag.y) < DRAG_THRESHOLD) return;
      clearTimeout(drag.timer); drag.timer = 0;
      drag.active = true;
      drag.tile.classList.add('dragging-src');
      var gh = document.createElement('div');
      gh.className = 'ghost';
      gh.textContent = drag.name;
      document.body.appendChild(gh);
      drag.ghost = gh;
      scrollTimer = setInterval(function () {
        if (!drag) return;
        var vh = window.innerHeight;
        if (drag.lastY < 70) window.scrollBy(0, -14);
        else if (drag.lastY > vh - 70) window.scrollBy(0, 14);
      }, 30);
    }
    e.preventDefault();
    drag.lastY = e.clientY;
    drag.ghost.style.left = (e.clientX + 12) + 'px';
    drag.ghost.style.top = (e.clientY + 12) + 'px';
    var over = dropElAt(e.clientX, e.clientY);
    setDropHighlight(over);
  });

  document.addEventListener('pointerup', function (e) {
    if (!drag || e.pointerId !== drag.pid) return;
    var d = drag;
    if (!d.active) { endDrag(); return; }
    var over = dropElAt(e.clientX, e.clientY);   // before endDrag: it depends on what is dragged
    endDrag();
    if (!over) return;
    if (d.device) { moveOperator(d.device, parseInt(over.getAttribute('data-gid'), 10) || 0); return; }
    var kind = over.getAttribute('data-drop');
    if (kind === 'pool') dropHeadset(d.id, d.from, { kind: 'pool' });
    else dropHeadset(d.id, d.from, { kind: 'group', gid: parseInt(over.getAttribute('data-gid'), 10) });
  });
  document.addEventListener('pointercancel', function (e) { if (drag && e.pointerId === drag.pid) endDrag(); });

  // ---- tile "groups" menu (keyboard / touch alternative to drag and drop) --------------------------
  function closeMenu() {
    if (openMenu && openMenu.el.parentNode) openMenu.el.parentNode.removeChild(openMenu.el);
    if (openMenu && openMenu.btn) openMenu.btn.setAttribute('aria-expanded', 'false');
    var wasOpen = !!openMenu;
    openMenu = null;
    if (wasOpen && pendingRender) renderAll();
  }
  function showMenu(btn) {
    closeMenu();
    var tile = btn.closest('.tile');
    var hid = parseInt(tile.getAttribute('data-hid'), 10);
    var m = document.createElement('div');
    m.className = 'menu';
    m.setAttribute('role', 'group');
    var html = '<div class="mt">' + esc(t('TileMenuTitle')) + '</div>';
    if (!groups.length) html += '<div class="mt">-</div>';
    var inAny = false;
    groups.forEach(function (g) {
      var on = g.headsetIds.indexOf(hid) >= 0; if (on) inAny = true;
      html += '<label><input type="radio" name="mg-' + hid + '" data-mgid="' + g.id + '"' + (on ? ' checked' : '') + '><span class="sw" style="background:' + esc(g.color) + '"></span>' + esc(g.name) + '</label>';
    });
    if (groups.length) html += '<label><input type="radio" name="mg-' + hid + '" data-mgid="0"' + (inAny ? '' : ' checked') + '>' + esc(t('PoolTitle')) + '</label>';
    html += '<label><input type="checkbox" data-mptt' + (serverState.off[hid] ? '' : ' checked') + '>' + esc(t('PttSwitch')) + '</label>';
    m.innerHTML = html;
    tile.appendChild(m);
    btn.setAttribute('aria-expanded', 'true');
    openMenu = { el: m, btn: btn, hid: hid };
    var first = m.querySelector('input');
    if (first) first.focus();
    m.addEventListener('change', function (e) {
      var cb = e.target;
      if (cb.hasAttribute('data-mptt')) { setHeadsetPtt(hid, cb.checked); return; }
      if (!cb.checked) return;
      var gid = parseInt(cb.getAttribute('data-mgid'), 10) || 0;
      var cur = groups.filter(function (g) { return g.headsetIds.indexOf(hid) >= 0; })[0];
      dropHeadset(hid, cur ? cur.id : 0, gid ? { kind: 'group', gid: gid } : { kind: 'pool' });
    });
  }

  // The "..." menu of a team block: Rename, Change colour, Delete team.
  function showTeamMenu(btn) {
    closeMenu();
    var gid = parseInt(btn.getAttribute('data-gmenu'), 10), head = btn.closest('.block-head');
    var m = document.createElement('div');
    m.className = 'menu gmenu-pop';
    m.setAttribute('role', 'menu');
    m.innerHTML = '<button type="button" role="menuitem" data-rename="' + gid + '">' + esc(t('RenameTeam')) + '</button>' +
      '<button type="button" role="menuitem" data-pickcolor="' + gid + '">' + esc(t('ChangeColor')) + '</button>' +
      '<button type="button" role="menuitem" class="danger" data-delgroup="' + gid + '">' + esc(t('DeleteGroup')) + '</button>';
    head.appendChild(m);
    btn.setAttribute('aria-expanded', 'true');
    openMenu = { el: m, btn: btn, gid: gid };
    m.querySelector('button').focus();
  }

  // Colour of a team: our own picker (a native colour input shows the phone's language and look): team colours,
  // then a rainbow "Custom" swatch that opens hue / lightness sliders and a hex field.
  var SWATCHES = ['#ef4444', '#f97316', '#f59e0b', '#eab308', '#84cc16', '#22c55e', '#14b8a6', '#06b6d4',
    '#3b82f6', '#6366f1', '#a855f7', '#ec4899', '#78716c', '#475569', '#111827', '#f8fafc'];
  function hslHex(h, l) {
    var sat = 0.85, li = l / 100, a = sat * Math.min(li, 1 - li);
    function ch(n) { var k = (n + h / 30) % 12, c = li - a * Math.max(-1, Math.min(k - 3, 9 - k, 1)); return ('0' + Math.round(c * 255).toString(16)).slice(-2); }
    return '#' + ch(0) + ch(8) + ch(4);
  }
  function showColorMenu(gid) {
    closeMenu();
    var blk = document.querySelector('.block[data-gid="' + gid + '"] .block-head'), g = groupById(gid);
    if (!blk || !g) return;
    var m = document.createElement('div');
    m.className = 'menu cmenu';
    m.setAttribute('role', 'dialog');
    m.setAttribute('aria-label', t('ChangeColor'));
    m.innerHTML = '<div class="mt">' + esc(t('ChangeColor')) + '</div><div class="swatches">' +
      SWATCHES.map(function (c) { return '<button type="button" class="swatch' + (c === g.color ? ' on' : '') + '" data-swatch="' + c + '" style="background:' + c + '" aria-label="' + c + '" title="' + c + '"></button>'; }).join('') +
      '<button type="button" class="swatch rainbow" data-custom-color title="' + esc(t('CustomColor')) + '" aria-label="' + esc(t('CustomColor')) + '"></button></div>' +
      '<div class="cpick" hidden>' +
        '<label class="crow"><span>' + esc(t('ColorHue')) + '</span><input type="range" min="0" max="359" value="210" data-hue class="hue"></label>' +
        '<label class="crow"><span>' + esc(t('ColorLight')) + '</span><input type="range" min="15" max="85" value="55" data-light class="light"></label>' +
        '<div class="crow"><span class="cprev" data-cprev></span><input type="text" maxlength="7" data-hex value="' + esc(g.color) + '" aria-label="Hex" spellcheck="false" autocapitalize="off"></div>' +
        '<div class="crow acts"><button type="button" class="btn" data-color-cancel>' + esc(t('Cancel')) + '</button><button type="button" class="btn primary" data-color-set>' + esc(t('ColorSet')) + '</button></div>' +
      '</div>';
    blk.appendChild(m);
    openMenu = { el: m, btn: null, gid: gid, color: true };
    var hue = m.querySelector('[data-hue]'), light = m.querySelector('[data-light]'), hex = m.querySelector('[data-hex]'), prev = m.querySelector('[data-cprev]');
    function paint(v) { prev.style.background = v; light.style.background = 'linear-gradient(90deg,#000,' + hslHex(+hue.value, 50) + ',#fff)'; }
    function fromSliders() { hex.value = hslHex(+hue.value, +light.value); paint(hex.value); }
    hue.addEventListener('input', fromSliders);
    light.addEventListener('input', fromSliders);
    hex.addEventListener('input', function () { if (/^#[0-9a-fA-F]{6}$/.test(hex.value)) paint(hex.value); });
    paint(g.color);
    var first = m.querySelector('.swatch.on') || m.querySelector('.swatch');
    if (first) first.focus();
  }

  // ---- page events ----------------------------------------------------------------------------------
  document.addEventListener('click', function (e) {
    var el = e.target;
    if (!el.closest) return;
    var warnDot = el.closest('.odot.warn');
    if (warnDot) { toast(warnDot.title, true); return; }   // a touch screen has no tooltip
    var menuBtn = el.closest('[data-menu]');
    if (menuBtn) { e.stopPropagation(); if (openMenu && openMenu.btn === menuBtn) closeMenu(); else showMenu(menuBtn); return; }
    var gmBtn = el.closest('[data-gmenu]');
    if (gmBtn) { e.stopPropagation(); if (openMenu && openMenu.btn === gmBtn) closeMenu(); else showTeamMenu(gmBtn); return; }
    var pick = el.closest('[data-pickcolor]');
    if (pick) { showColorMenu(parseInt(pick.getAttribute('data-pickcolor'), 10)); return; }
    var sw = el.closest('[data-swatch]');
    if (sw && openMenu && openMenu.color) { var sg = openMenu.gid, sc = sw.getAttribute('data-swatch'); closeMenu(); saveGroup(sg, { color: sc }); return; }
    if (el.closest('[data-custom-color]') && openMenu && openMenu.color) { openMenu.el.querySelector('.cpick').hidden = false; openMenu.el.querySelector('.cpick input').focus(); return; }
    if (el.closest('[data-color-set]') && openMenu && openMenu.color) { var cg = openMenu.gid, cv = openMenu.el.querySelector('[data-hex]').value; closeMenu(); if (/^#[0-9a-fA-F]{6}$/.test(cv)) saveGroup(cg, { color: cv.toLowerCase() }); return; }
    if (el.closest('[data-color-cancel]')) { closeMenu(); return; }
    if (openMenu && openMenu.color && el.closest('.menu')) return;
    if (openMenu && !el.closest('.menu')) closeMenu();

    var ren = el.closest('[data-rename]');
    if (ren) { closeMenu(); editingGroup = parseInt(ren.getAttribute('data-rename'), 10); pendingRender = false; renderAll(true); focusEdit(); return; }
    var del = el.closest('[data-delgroup]');
    if (del) { closeMenu(); deleteGroup(parseInt(del.getAttribute('data-delgroup'), 10)); return; }
    var cs = el.closest('[data-conf-switch]');
    if (cs) { switchConference(cs.getAttribute('data-conf-switch')); return; }
    if (el.closest('#rail-join')) { pressJoin(teamTarget()); return; }
    var jh = el.closest('[data-join-h]');
    if (jh) { pressJoin({ type: 'headset', id: parseInt(jh.getAttribute('data-join-h'), 10) }); return; }
    var hmb = el.closest('[data-hmute]');
    if (hmb) {
      var mh = parseInt(hmb.getAttribute('data-hmute'), 10);
      if (hmuted[mh]) delete hmuted[mh]; else hmuted[mh] = true;
      if (listens[mh]) listenSetMute(mh, listens[mh]);
      updateDynamic(); return;
    }
    var tli = el.closest('[data-team]');
    if (tli) { var tv = tli.getAttribute('data-team'); setTeam(tv === 'all' ? { type: 'all', id: 0 } : { type: 'group', id: parseInt(tv, 10) }); return; }
    if (el.closest('[data-mute]')) { pressMute(); return; }
    if (el.closest('.tile-levels, .levels, label.own')) return;
    var lt = el.closest('[data-listen-target]');
    if (lt) { toggleListenTarget({ type: lt.getAttribute('data-listen-target'), id: parseInt(lt.getAttribute('data-listen-id'), 10) || 0 }); return; }
    var lb = el.closest('[data-listen]');
    if (lb) { var lid = parseInt(lb.getAttribute('data-listen'), 10), ll = listens[lid]; if (ll && (ll.blocked || ll.nearPc)) toggleListen(lid); return; }
    var blk = el.closest('.block');
    if (blk && !el.closest('button, input, label, .tile')) selectTarget({ type: 'group', id: parseInt(blk.getAttribute('data-gid'), 10) });
  });

  function commitRename(input) {
    var id = parseInt(input.getAttribute('data-gedit'), 10);
    var g = groupById(id);
    var val = input.value.trim();
    editingGroup = 0;
    if (g && val && val !== g.name) { g.name = val; saveGroup(id, { name: val }); }
    renderAll();
  }
  document.addEventListener('keydown', function (e) {
    var input = e.target.closest && e.target.closest('.gname-edit');
    if (!input) return;
    if (e.key === 'Enter') { e.preventDefault(); input.blur(); }
    else if (e.key === 'Escape') { e.preventDefault(); input.setAttribute('data-cancel', '1'); input.blur(); }
  });
  document.addEventListener('focusout', function (e) {
    var input = e.target.closest && e.target.closest('.gname-edit');
    if (!input) return;
    if (input.getAttribute('data-cancel')) { editingGroup = 0; renderAll(); return; }
    commitRename(input);
  });
  document.addEventListener('change', function (e) {
    var ow = e.target.closest && e.target.closest('[data-own]');
    if (ow) {
      var oid = parseInt(ow.getAttribute('data-own'), 10);
      if (ow.checked) { ownOpen[oid] = true; renderLevels(); }
      else { delete ownOpen[oid]; if (levelOwn(oid)) levelPost({ headsetId: oid, reset: true }); else renderLevels(); }
      return;
    }
    var rc = e.target.closest && e.target.closest('[data-recolor]');
    if (rc) saveGroup(parseInt(rc.getAttribute('data-recolor'), 10), { color: rc.value });
  });

  // Registers the typed name ('' = draw one nobody else has) and shows the name the server kept.
  function claimOperator(name, not) {
    return VC.claimName(name, not).then(function (r) {
      if (talk) return;
      opName = r.name;
      $('op-name').value = r.name;
      validateOperator();
      voice.renamed();
      if (r.inUse) toast(t('OperatorInUse', r.name), true);
    }).catch(function () { if (!opName) { opName = 'Operator'; $('op-name').value = opName; validateOperator(); } });
  }
  function validateOperator() {
    var v = $('op-name').value;
    var inp = $('op-name');
    $('op-path').textContent = operatorPath(v);
    var bad = v.trim() === '';
    inp.classList.toggle('invalid', bad && inp.getAttribute('data-touched') === '1');
    inp.setAttribute('aria-invalid', bad && inp.getAttribute('data-touched') === '1' ? 'true' : 'false');
    var hint = $('op-hint');
    if (!bad && !nameHasUsableChar(v)) hint.title = t('OperatorNoLetters'); else hint.title = '';
  }

  function applyStaticTexts() {
    var els = document.querySelectorAll('[data-t]');
    for (var i = 0; i < els.length; i++) els[i].textContent = t(els[i].getAttribute('data-t'));
    var tts = document.querySelectorAll('[data-t-title]');
    for (var ti = 0; ti < tts.length; ti++) { var tx = t(tts[ti].getAttribute('data-t-title')); tts[ti].title = tx; tts[ti].setAttribute('aria-label', tx); }
    $('page-title').textContent = t('PageTitle');
    document.title = t('PageTitle') + ' - VR Headset Manager';
    $('op-name').setAttribute('placeholder', t('OperatorPlaceholder'));
    setText($('hk-label'), window.VRHMHotkey.label(hotkeyValue()));
    renderMic();
  }

  // ---- settings sheet, Stop all confirmation, view tabs ----------------------------------------------------
  function overlayOpen() { return !$('sheet').hidden || !$('dlg-stop').hidden; }
  function openSheet() { $('sheet').hidden = false; fillMicDevices(); var c = $('sheet-close'); if (c) c.focus(); }
  function closeOverlays() {
    if (!$('sheet').hidden) { $('sheet').hidden = true; $('btn-gear').focus(); }
    if (!$('dlg-stop').hidden) closeStopDialog(false);
  }
  // On air off (or Emergency stop all) asks first; Stop all unlocks once "I understand" is ticked.
  var stopFromSwitch = false;
  function openStopDialog(fromSwitch) {
    stopFromSwitch = !!fromSwitch;
    $('chk-understand').checked = false;
    $('stop-go').disabled = true;
    $('dlg-stop').hidden = false;
    $('stop-cancel').focus();
  }
  function closeStopDialog(done) {
    $('dlg-stop').hidden = true;
    if (!done && stopFromSwitch) $('onair-sw').checked = participating;
    stopFromSwitch = false;
  }
  function setParticipating(on) {
    participating = on;
    $('onair-sw').checked = on;
    document.body.classList.toggle('offair', !on);
    $('chips').removeAttribute('data-sig');
    updateDynamic();
  }
  function setView(v) {
    view = v === 'groups' ? 'groups' : 'call';
    lsSet('vrhm-talk-view', view);
    $('view-call').hidden = view !== 'call';
    $('view-groups').hidden = view !== 'groups';
    ['call', 'groups'].forEach(function (k) { var b = $('tab-' + k); b.classList.toggle('on', view === k); b.setAttribute('aria-selected', view === k ? 'true' : 'false'); });
  }
  function bindPageControls() {
    $('tab-call').addEventListener('click', function () { setView('call'); });
    $('tab-groups').addEventListener('click', function () { setView('groups'); });
    setView(dock ? 'call' : view);
    $('team-sel').addEventListener('change', function () { var v = this.value; setTeam(v === 'all' ? { type: 'all', id: 0 } : { type: 'group', id: parseInt(v, 10) }); });
    $('btn-gear').addEventListener('click', openSheet);
    $('sheet-close').addEventListener('click', closeOverlays);
    $('sheet').addEventListener('click', function (e) { if (e.target === this) closeOverlays(); });
    $('onair-sw').addEventListener('change', function () { if (this.checked) setParticipating(true); else goOffAir(true); });
    $('btn-stopall').addEventListener('click', function () { $('sheet').hidden = true; openStopDialog(false); });
    $('chk-understand').addEventListener('change', function () { $('stop-go').disabled = !this.checked; });
    $('stop-cancel').addEventListener('click', function () { closeStopDialog(false); });
    $('dlg-stop').addEventListener('click', function (e) { if (e.target === this) closeStopDialog(false); });
    $('stop-go').addEventListener('click', function () { closeStopDialog(true); stopAll(); });
    // Sound processing and the talk key: kept in this browser.
    $('chk-echo').checked = lsGet('vrhm-talk-echo') !== '0';
    $('chk-echo').addEventListener('change', function () { lsSet('vrhm-talk-echo', this.checked ? '1' : '0'); stopTalk(); voice.prepare(); });
    $('chk-agc').checked = lsGet('vrhm-talk-agc') ? lsGet('vrhm-talk-agc') === '1' : !(cfg.settings && cfg.settings.listenAgc === false);
    $('chk-agc').addEventListener('change', function () { lsSet('vrhm-talk-agc', this.checked ? '1' : '0'); toast(t('Saved')); });
    var stopCapture = null;
    $('btn-setkey').addEventListener('click', function () {
      var btn = this;
      if (stopCapture) { stopCapture(); stopCapture = null; btn.textContent = t('SetKey'); return; }
      btn.textContent = t('SetKeyWait');
      stopCapture = window.VRHMHotkey.capture(function (code) {
        stopCapture = null; lsSet('vrhm-talk-hotkey', code); btn.textContent = t('SetKey'); applyStaticTexts(); updateDynamic();
      }, function (ev, why) { toast(why, true); }, function () { stopCapture = null; btn.textContent = t('SetKey'); });
    });
    if (dock) document.body.classList.add('dock');
  }

  // On air off: only this operator on this page. Leaves the call, ends a talk or announcement of this page and
  // stops its listens; conferences and the other operators go on. The whole application is switched on / off in
  // the configuration (PTT.enabled), which ends every communication on the server.
  function goOffAir(tell) {
    joined = null;
    annPending = null;
    if (talk) stopTalk();
    voice.stopLocal();
    listenTargets = {};
    priv = null; privOwned = {};
    var heardIds = numericListenIds();
    Object.keys(listens).forEach(listenStopLocal);
    if (heardIds.length) api('POST', '/api/voice/listen', { headsetIds: heardIds, on: false, ifUnused: true }, 30000).catch(function () {});
    confHear = {};
    joinSync();
    applyHalfDuplex();
    setParticipating(false);
    if (tell) toast(t('OffAirDone'));
  }

  function stopAll() {
    joined = null;
    voice.stopLocal();
    listenTargets = {};
    Object.keys(listens).forEach(listenStopLocal);
    confHear = {}; joinHear = null;
    applyHalfDuplex();
    updateDynamic();
    // The emergency stop goes out at once, and once more through the talk chain: a start still in flight
    // is then followed by a stop-all even when the server handled the two requests out of order.
    voice.queue(function () { return api('POST', '/api/voice/stop-all', {}, 15000); });
    api('POST', '/api/voice/stop-all', {}, 15000).then(function (r) {
      var d = r.data || {};
      if (r.ok && d.ok) toast(t('StopAllDone'));
      else if (r.ok) toast(t('StopAllPartial'), true);
      else toast(d.error || t('ErrGeneric'), true);
      return pollState().catch(function () {});
    }).catch(function () { toast(t('ErrGeneric'), true); });
  }

  function init() {
    // banners and texts first, with the English defaults
    // The name typed (or drawn) on this device is kept; the server gives a device without one a name nobody else has.
    opName = VC.storedName();
    $('op-name').value = opName;
    $('op-dice').addEventListener('click', function () {
      claimOperator('', opName);
    });
    $('op-name').addEventListener('input', function () { this.setAttribute('data-touched', '1'); validateOperator(); opName = this.value.trim(); });
    $('op-name').addEventListener('change', function () { claimOperator(this.value.trim(), ''); });
    validateOperator();
    applyStaticTexts();
    updateBanners();

    bindMicTest();
    bindPageControls();
    $('mic-device').addEventListener('change', onMicDeviceChange);
    fillMicDevices();
    $('btn-newgroup').addEventListener('click', createGroup);
    $('btn-scope-global').addEventListener('click', function () { moveOperator(myDevice(), 0); });
    $('chk-halfduplex').checked = lsGet(HALF_DUPLEX_KEY) === '1';
    $('chk-halfduplex').addEventListener('change', function () { lsSet(HALF_DUPLEX_KEY, this.checked ? '1' : '0'); applyHalfDuplex(); });
    window.CallMode.bind($('call-mode'), { t: t, text: false });
    $('call-mode').classList.add('small');
    window.CallMode.onChange(function (here) {
      // here = changed on this page (false: another page of this browser changed it). It never ends a call: a press
      // join becomes a real call in phone mode, a Join stays a Join in walkie-talkie.
      if (joined && phone()) joined.tail = false;
      if (priv && priv.source !== 'remote') privateUp({ id: priv.id }, true);   // a private hold or call ends: its button changes kind
      joinTalk();                    // phone call: the microphone opens unless muted; walkie-talkie: it closes
      updateDynamic();
    });

    var q = '/api/voice/config?operator=' + encodeURIComponent(opName);
    api('GET', q, undefined, 8000).then(function (r) {
      if (r.ok && r.data && r.data.ok) {
        cfg = r.data;
        texts = r.data.texts || {};
      }
    }).catch(function () {}).then(function () {
      window.CallMode.configure(cfg.settings);
      applyStaticTexts();
      updateBanners();
      return Promise.all([loadHeadsets(), loadGroups(), claimOperator(opName, '')].map(function (p) { return p.catch(function () {}); }));
    }).then(function () {
      renderAll();
      voice.prepare();
      setInterval(function () { if (!talk && document.activeElement !== $('op-name')) claimOperator(opName, ''); }, 300000);   // keeps the name reserved
      remoteStart();
      if (window.LiveEvents) window.LiveEvents.subscribe('app_kv', confNudge);
      var poll = window.VRHM && window.VRHM.poll;
      if (poll) {
        poll(pollState, { intervalMs: 1000, hiddenIntervalMs: 5000, maxBackoffMs: 8000 });
        poll(function () { return Promise.all([loadOnline(), loadHeadsets()]); }, { intervalMs: 8000, hiddenIntervalMs: 30000, maxBackoffMs: 30000 });
        poll(function () { return uiBusy() ? null : enqueue(loadGroups); }, { intervalMs: 10000, hiddenIntervalMs: 30000, maxBackoffMs: 30000 });
      } else {
        setInterval(function () { pollState().catch(function () {}); }, 1000);
      }
    });
  }

  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', init); else init();
}());
