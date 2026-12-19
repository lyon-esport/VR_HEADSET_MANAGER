/*
 * vrhm_talk.js - Talk page (push to talk) of VR Headset Manager. See docs/voice-ptt.md.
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
    PageTitle: 'Talk to players',
    NoMicTitle: 'The microphone is not available in this browser.',
    NoMicBody: 'Browsers only allow the microphone on an HTTPS page or on localhost, and this page was opened over plain HTTP. You can still control groups, listen to players and use the buttons, but no voice is sent.',
    DisabledTitle: 'Push to talk is disabled.',
    DisabledBody: 'Enable it in the application configuration (Push to talk section).',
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
    ListenSkipOff: 'push to talk off',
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
    GroupsTitle: 'Groups',
    NewGroup: '+ New group',
    NewGroupName: 'Group {0}',
    PoolTitle: 'Unassigned headsets',
    PoolEmpty: 'Every headset is in a group.',
    BlockEmpty: 'Drop headsets here.',
    NoHeadsets: 'No headset is registered yet.',
    Rename: 'Click to rename',
    Recolor: 'Group colour',
    DeleteGroup: 'Delete group',
    ConfirmDelete: 'Delete the group "{0}"? The headsets stay registered.',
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
    ConferenceOffState: 'push to talk off',
    ConferenceJoining: 'joining',
    ConferenceError: 'microphone muted on the headset',
    Announce: 'ANNOUNCE',
    AnnounceOn: 'ANNOUNCING',
    AnnounceTip: 'Only you are heard: conferences and the other operators are silent until you release.',
    AnnounceBanner: 'ANNOUNCEMENT - {0} to {1}. Conferences and other operators are silent.',
    MicPathApp: 'Sound sent by the VRHM app of the headset',
    MicPathScrcpy: 'Sound captured by scrcpy (longer delay)',
    TalkFailed: 'Talk failed: {0}',
    TalkPartial: 'Not reached: {0}',
    Disabled: 'Push to talk is disabled in the configuration.',
    ServerError: 'Server error.',
    Saved: 'Saved.',
    ErrGeneric: 'The request failed.',
    Help: 'Join a team, everybody or a headset to hear the players at once. Phone call mode: your microphone stays open while you are in; Mute to only listen. Walkie-talkie mode: hold Hold to talk (or the {0} key) to talk. Start conference lets the players of a team hear each other; Stop conference takes everybody out. Announce: the players hear only you. Drag a headset tile onto another group to move it there (a headset is in one team only). Drop it on Unassigned to take it out of its team. Drag an operator to the global section or to a group: an operator in a group talks to that group only.',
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
    PttOffTitle: 'Push to talk is off on this headset. Open its menu to turn it on.',
    PttOffGroup: 'Push to talk is off on every headset of this group.',
    PttSwitch: 'Push to talk on this headset',
    PttSwitchLater: 'Saved. The headset gets it when it answers.'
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
  var SHOW_OFFLINE_KEY = 'vrhm-talk-show-offline';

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
    var m = listenMuted(hid), lv = levelOf(Number(hid), 'mic') / 100;
    l.micLevel = lv;
    if (l.gain) l.gain.gain.value = m ? 0 : (l.nearPc ? NEAR_PC_GAIN : 1) * lv;
    if (l.audio) { l.audio.muted = l.viaBus || m; try { l.audio.volume = Math.min(1, lv); } catch (e) {} }
  }

  // ---- voice levels of the headsets (GET/POST /api/voice/levels, also in every state poll) -----------------------
  // speaker = how loud the operator voice plays in a headset (0-100 %), mic = how loud the player is heard here
  // (0-200 %). One global pair; "Customize per headset" shows a pair on each tile (a headset value wins).
  var LEVEL_MAX = { speaker: 100, mic: 200 }, LEVEL_STEP = { speaker: 5, mic: 10 };
  var levelsCustom = VC.lsGet('vrhm-levels-custom') === '1', levelEdit = null, levelSent = {};
  function levelsKeep(l) { return (levelEdit && serverState.levels) ? serverState.levels : (l || serverState.levels); }   // never under a moving slider
  function levelOwn(id) { var l = serverState.levels; if (!l) return null; for (var i = 0; i < (l.headsets || []).length; i++) if (l.headsets[i].id === id) return l.headsets[i]; return null; }
  function levelOf(id, kind) {
    var l = serverState.levels, own = id ? levelOwn(id) : null;
    if (own && own[kind] != null) return own[kind];
    if (l && l[kind] != null) return l[kind];
    return kind === 'mic' ? 100 : 50;
  }
  function levelSlider(kind, id) {
    var v = levelOf(id, kind), own = id && levelOwn(id) && levelOwn(id)[kind] != null;
    return '<label class="lv' + (own ? ' own' : '') + '" title="' + esc(t(kind === 'speaker' ? 'LevelSpeakerTip' : 'LevelMicTip')) + '"><span>' + (kind === 'speaker' ? '\uD83D\uDD0A' : '\uD83C\uDFA4') + (id ? '' : ' ' + esc(t(kind === 'speaker' ? 'LevelSpeaker' : 'LevelMic'))) + '</span>' +
      '<input type="range" min="0" max="' + LEVEL_MAX[kind] + '" step="' + LEVEL_STEP[kind] + '" value="' + v + '" data-level="' + kind + '" data-lhid="' + id + '" aria-label="' + esc(t(kind === 'speaker' ? 'LevelSpeaker' : 'LevelMic')) + '">' +
      '<output>' + v + ' %</output></label>';
  }
  function renderLevels() {
    var g = $('levels-global');
    if (g && !(levelEdit && g.contains(levelEdit))) {
      var sig = ['g', levelOf(0, 'speaker'), levelOf(0, 'mic'), levelsCustom].join('|');
      if (g.getAttribute('data-sig') !== sig) {
        // Per-headset mode: each tile has its own sliders, the global ones are hidden (only the toggle stays).
        g.innerHTML = (levelsCustom ? '' : levelSlider('speaker', 0) + levelSlider('mic', 0)) +
          '<button type="button" class="btn small btn-custom" data-levels-custom aria-pressed="' + levelsCustom + '">' + esc(t(levelsCustom ? 'LevelsCustomOn' : 'LevelsCustom')) + '</button>';
        g.setAttribute('data-sig', sig);
      }
    }
    var tiles = document.querySelectorAll('.tile[data-hid]');
    for (var i = 0; i < tiles.length; i++) {
      var tile = tiles[i], id = parseInt(tile.getAttribute('data-hid'), 10), box = tile.querySelector('[data-tlevels]');
      if (!box) { box = document.createElement('div'); box.className = 'tile-levels'; box.setAttribute('data-tlevels', id); tile.appendChild(box); }
      box.hidden = !levelsCustom;
      if (!levelsCustom || (levelEdit && box.contains(levelEdit))) continue;
      var own = levelOwn(id), sig2 = [levelOf(id, 'speaker'), levelOf(id, 'mic'), !!own, own && own.speaker, own && own.mic].join('|');
      if (box.getAttribute('data-sig') === sig2) continue;
      box.innerHTML = levelSlider('speaker', id) + levelSlider('mic', id) + (own ? '<button type="button" class="btn small" data-level-reset="' + id + '" title="' + esc(t('LevelResetTip')) + '">' + esc(t('LevelReset')) + '</button>' : '');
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
    var kind = input.getAttribute('data-level'), id = parseInt(input.getAttribute('data-lhid'), 10) || 0, key = kind + ':' + id;
    var out = input.parentNode.querySelector('output');
    if (out) out.textContent = input.value + ' %';
    clearTimeout(levelSent[key]);
    levelSent[key] = setTimeout(function () { levelPost({ headsetId: id, kind: kind, value: parseInt(input.value, 10) || 0 }); }, now ? 0 : 300);
  }
  document.addEventListener('input', function (e) { var el = e.target; if (el.matches && el.matches('input[data-level]')) { levelEdit = el; levelSend(el, false); } });
  document.addEventListener('change', function (e) { var el = e.target; if (el.matches && el.matches('input[data-level]')) { levelSend(el, true); setTimeout(function () { if (levelEdit === el) levelEdit = null; }, 1500); } });

  function selectTarget(tg) { if (tg.announce) return; selected = { type: tg.type, id: tg.id || 0 }; updateDynamic(); }

  function startTalk(target, source) {
    if (talk && talk.key === targetKey(target)) return;
    var offWhy = targetOff(target);
    if (offWhy) { toast(offWhy, true); return; }
    selectTarget(target);
    if (target.announce) { announceWithSound(target, source); return; }
    voice.start(target, source);
  }
  function stopTalk() { annPending = null; voice.stop(); }

  // An Announce first plays the announcement sound in the headsets (POST /api/voice/sound: the server knows the
  // choice; none or the headset chime answer played=false at once), then the microphone opens once it ended.
  // Released meanwhile = no talk.
  var annPending = null;
  function announceWithSound(target, source) {
    if (annPending) return;
    var mine = annPending = { target: target, source: source };
    var go = function () { if (annPending === mine) { annPending = null; voice.start(target, source); } };
    api('POST', '/api/voice/sound', { kind: 'announce', operator: opName }, 8000).then(function (r) {
      var d = r && r.data;
      if (!d || !d.ok || !d.played) { go(); return; }
      toast(t('AnnounceSound'));
      playSoundLocal(cfg.settings && cfg.settings.announceSound, (d.leadMs || 0));
      setTimeout(go, (d.leadMs || 0) + Math.round((d.durationSec || 0) * 1000) + 150);
    }, go);
  }
  // The operator hears the sound the headsets play (conference start / end, announcement) on this page too.
  var sndAudio = null;
  function playSoundLocal(id, delayMs) {
    if (!id || id === 'none' || id === 'chime') return;
    setTimeout(function () {
      try { if (sndAudio) sndAudio.pause(); sndAudio = new Audio('/api/voice/sound-file?id=' + encodeURIComponent(id)); sndAudio.play().catch(function () {}); } catch (e) {}
    }, delayMs || 0);
  }

  // Press and release as seen from a button or a key. source: 'pointer' | 'key'.
  // Hold to talk (walkie-talkie, joined) and Announce: the microphone is open while held.
  function pttDown(target, source) {
    selectTarget(target);
    // Walkie-talkie: the players of the place are heard while the button is held (a join left on release, see
    // tailCheck; settings.answerTailSec keeps hearing them that long after they went quiet, default 0).
    if (!phone() && !target.announce && !targetOff(target)) { if (!joinedTo(target)) join(target); tailArm(); }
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
  function pttUp(target, source) {
    if (annPending && annPending.source === source && targetKey(annPending.target) === targetKey(target)) { annPending = null; return; }
    if (talk && talk.key === targetKey(target) && talk.source === source) stopTalk();
  }

  function targetOfButton(btn) {
    var type = btn.getAttribute('data-target-type') || btn.getAttribute('data-target');
    if (btn.hasAttribute('data-announce')) return { type: 'all', id: 0, announce: true };
    if (type === 'all') return { type: 'all', id: 0 };
    return { type: type, id: parseInt(btn.getAttribute('data-target-id'), 10) || 0 };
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
  function isHotkey(e) { return window.VRHMHotkey.matches(e, cfg.settings && cfg.settings.hotkey); }
  var keyHeld = null;
  document.addEventListener('keydown', function (e) {
    if (e.key === 'Escape') { cancelDrag(); closeMenu(); return; }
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
    keyHeld = e.key;
    pttDown(target, 'key');
  });
  document.addEventListener('keyup', function (e) {
    if (keyHeld === null) return;
    if (!(isHotkey(e) || e.key === keyHeld)) return;
    e.preventDefault();
    keyHeld = null;
    if (talk && talk.source === 'key') stopTalk();
  });
  // Losing focus or hiding the page releases a held talk: a stuck open microphone is worse than a cut word.
  // Focus loss releases a held talk only: a phone call keeps going (the operator may be in another app or tab).
  // A hidden tab ends every other talk, a closing page ends everything.
  function resetHeld() {
    heldBtn = null; heldId = null; holdPointer = false; keyHeld = null;
    if (pendingRender) { pendingRender = false; renderAll(); }
  }
  window.addEventListener('blur', function () {
    if (talk && talk.source !== 'call' && talk.source !== 'remote') stopTalk();   // a remote (Stream Deck) talk keeps going: the operator is at the deck, not in this window
    resetHeld();
  });
  document.addEventListener('visibilitychange', function () {
    if (!document.hidden) return;
    if (talk && talk.source !== 'remote' && talk.source !== 'call') stopTalk();   // remote talk: guarded by remoteGuard (key up, max duration, lost link)
    resetHeld();
  });
  window.addEventListener('pagehide', function () {
    voice.close();
    talk = null;
    if (joinHear && joinHear.ids.length && navigator.sendBeacon) { try { navigator.sendBeacon('/api/voice/listen', new Blob([JSON.stringify({ headsetIds: joinHear.ids, on: false, ifUnused: true })], { type: 'application/json' })); } catch (e) {} }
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
  function remoteIsOwner() { return !remote.pages.length || remote.pages[0] === pageId; }

  function remoteRelease() {
    if (!remoteHeld()) return;
    toast(t('RemoteReleased'), true);
    remote.holdId = '';
    stopTalk();
  }

  function remoteApply(cmd, firstRead) {
    if (firstRead && cmd.ageMs > REMOTE_FIRST_READ_MS) return;
    var mine = remoteHeld() && cmd.holdId === remote.holdId;
    if (cmd.action === 'hold') {
      if (mine) remote.beatAt = Date.now();
      return;
    }
    if (cmd.action === 'up') {
      if (mine) { remote.holdId = ''; stopTalk(); }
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
    if (!phone() && !rt.announce && !targetOff(rt)) { if (!joinedTo(rt)) join(rt); tailArm(); }   // walkie-talkie: hear the answer
    startTalk(rt, 'remote');
    if (remoteHeld()) {
      remote.holdId = cmd.holdId;
      remote.beatAt = Date.now();
      remote.deadline = Date.now() + maxTalkSec * 1000;
      remoteSchedule();
    }
  }

  function remoteBanner() {
    var el = $('ban-dup');
    if (el) el.hidden = remote.pages.length <= 1;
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
    if (window.LiveEvents) window.LiveEvents.subscribe('app_kv', remoteNudge);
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
    var o = VC.listenGuardOptions(cfg.settings);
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
      listenStopLocal(hid);
      api('POST', '/api/voice/listen', { headsetId: hid, on: false }, 15000).catch(function () {});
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
      if (ids.length) api('POST', '/api/voice/listen', { headsetIds: ids, on: false }, 30000).catch(function () {});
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
      if (skipped) toast(t('ListenSkipped', skipped));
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
    var j = joined, want = !!(j && phone() && !j.muted);
    if (want && !(talk && talk.key === j.key)) { if (!talk || talk.source === 'call') startTalk(j.target, 'call'); }
    else if (!want && talk && talk.source === 'call') stopTalk();
  }
  function join(tg) {
    if (targetOff(tg)) { toast(targetOff(tg), true); return; }
    VC.ensureAudioCtx();
    if (joined && joined.key === targetKey(tg)) return;
    if (talk && talk.source === 'call') stopTalk();
    joined = { key: targetKey(tg), target: tg, muted: false, at: Date.now(), tail: !phone(), quietFrom: Date.now() };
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
      var j = joined ? { type: joined.target.type, id: joined.target.id || 0, muted: !!joined.muted, at: joined.at, ids: targetHeadsetIds(joined.target), place: targetLabel(joined.target) } : null;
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
  // One place (everybody, a group, a headset): status line, Join / Leave, then Mute (phone call) or Hold to talk
  // (walkie-talkie) while joined, and Start / Stop conference for a group or everybody. Rebuilt only when its state
  // changes, never under a held button.
  function sessHolder(type, id) {
    return '<div class="sess' + (type === 'headset' ? ' mini' : '') + '" data-sess data-type="' + type + '" data-id="' + id + '"></div>';
  }
  function sessTarget(el) { var type = el.getAttribute('data-type'); return { type: type, id: type === 'all' ? 0 : parseInt(el.getAttribute('data-id'), 10) || 0 }; }
  function sessPlaceName(tg) { var g = tg.type === 'group' ? groupById(tg.id) : null; return g ? g.name : ''; }
  function sessHtml(tg, me, c, ck, empty, why, muted, cover) {
    var mini = tg.type === 'headset', gn = sessPlaceName(tg), h = '';
    if (!mini) h += '<span class="conf-text"></span>';
    if (cover) why = '';
    var label = cover ? t('InCallWith', cover.place || '') : me ? (mini ? t('LeaveCall') : c ? t('LeaveConference') : tg.type === 'all' ? t('LeaveAll') : t('LeaveGroup', gn))
                   : (mini ? t('JoinCall') : c ? t('JoinConference') : tg.type === 'all' ? t('JoinAll') : t('JoinGroup', gn));
    var off = !me && (empty || !!why);
    if (!phone()) {
      // Walkie-talkie: one Hold to talk button per place, nothing else. The press also hears the place (answer tail).
      h += '<div class="sess-row"><button type="button" class="ptt hold' + (mini ? ' mini' : '') + '" data-target-type="' + tg.type + '" data-target-id="' + tg.id + '" aria-pressed="false"' + (off ? ' disabled' : '') +
        ' title="' + esc(empty ? t('PttEmptyGroup') : why || t('HoldToTalkTip')) + '">' + esc(t('HoldToTalk')) + '</button></div>';
    } else {
      h += '<div class="sess-row"><button type="button" class="join' + (me ? ' leave' : '') + (mini ? ' mini' : '') + '" data-join aria-pressed="' + me + '"' + (off ? ' disabled' : '') +
        ' title="' + esc(cover ? t('InCallWithTip', cover.place || '') : empty ? t('PttEmptyGroup') : why || (me ? '' : t(mini ? 'JoinCallTip' : 'JoinTip'))) + '"><span data-jtext>' + esc(label) + '</span></button>';
      if (me) h += '<button type="button" class="mute' + (muted ? ' on' : '') + (mini ? ' mini' : '') + '" data-mute aria-pressed="' + !!muted + '" title="' + esc(t('MuteTip')) + '">' + esc(t(muted ? 'Muted' : 'Mute')) + '</button>';
      h += '</div>';
    }
    if (ck) h += '<button type="button" class="conf-btn' + (c ? ' on' : '') + '" data-conf-switch="' + ck + '"' + (confBusy[ck] || (empty && !c) ? ' disabled' : '') + ' title="' + esc(t('ConferenceTip')) + '">' + esc(t(c ? 'ConfStop' : 'ConfStart')) + '</button>';
    return h;
  }
  var CONF_STATES = { offline: 'ConferenceOffline', old: 'ConferenceOld', off: 'ConferenceOffState', joining: 'ConferenceJoining', error: 'ConferenceError' };
  function renderSessions() {
    var els = document.querySelectorAll('[data-sess]');
    for (var i = 0; i < els.length; i++) {
      var el = els[i], tg = sessTarget(el), oth = !joined && otherTo(tg), cover = tg.type === 'headset' ? coveringCall(tg.id) : null;
      var jn = cover || (oth ? other() : joined), me = joinedTo(tg) || oth || !!cover, ck = confKeyOf(tg), c = ck ? conference(ck) : null;
      var empty = tg.type === 'group' && !(groupById(tg.id) && groupById(tg.id).headsetIds.length);
      var why = targetOff(tg) || '';
      var sig = [me, me && !!jn.muted, phone(), !!c, !!confBusy[ck], empty, why, sessPlaceName(tg), cover ? cover.place : ''].join('|');
      if (el.getAttribute('data-sig') !== sig && !(heldBtn && el.contains(heldBtn))) { el.innerHTML = sessHtml(tg, me, c, ck, empty, why, me && !!jn.muted, cover); el.setAttribute('data-sig', sig); }
      if (me && !cover && tg.type === 'headset' && phone()) {
        var jt = el.querySelector('[data-jtext]'), lt = t('LeaveCall') + ' ' + window.CallMode.duration(Date.now() - jn.at);
        if (jt && jt.textContent !== lt) jt.textContent = lt;
      }
      var tx = el.querySelector('.conf-text');
      if (!tx) continue;
      var txt = '', cls = 'conf-text', tip = '';
      if (c) {
        var ok = c.headsets.filter(function (h) { return h.state === 'ok'; }).length;
        var talking = c.headsets.filter(function (h) { return h.speaking; }).map(function (h) { return h.name; });
        tip = c.headsets.filter(function (h) { return h.state !== 'ok'; }).map(function (h) { return h.name + ': ' + t(CONF_STATES[h.state] || 'ConferenceJoining'); }).join('\n');
        if (c.waiting) { txt = t('ConferenceWaiting'); cls += ' warn'; }
        else if (!c.running) txt = c.headsets.some(function (h) { return h.state !== 'offline'; }) ? t('ConferenceStarting') : t('ConferenceNoOnline');
        else if (c.paused) { txt = t('ConferencePaused'); cls += ' warn'; }
        else if (talking.length) { txt = t('ConferenceTalking', talking.join(', ')); cls += ' talk'; }
        else txt = c.headsets.length ? t('ConferenceIn', ok, c.headsets.length) : t('ConferenceEmpty');
        cls += ' running';
      } else txt = me ? t('JoinedNoConference') : t('ConferenceOffText');
      if (me) { txt = t('JoinedYou') + ' - ' + txt; cls += ' me'; }
      if (tx.textContent !== txt) tx.textContent = txt;
      tx.className = cls; tx.title = tip;
    }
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
      var gid = parseInt(boxes[i].getAttribute('data-ops'), 10);
      var here = registry.filter(function (o) { return (o.scopeId || 0) === gid && (o.connected || o.device === myDevice() || talking[o.path]); })
        .sort(function (x, y) { return x.name.localeCompare(y.name, undefined, { numeric: true, sensitivity: 'base' }); });
      var html = here.length ? here.map(function (o) {
        var mine = o.device === myDevice(), label = o.name + (mine ? ' (' + t('ScopeYou') + ')' : '');
        return '<button type="button" class="opchip' + (mine ? ' me' : '') + (talking[o.path] ? ' air' : '') + '" data-opgrip="' + esc(o.device) + '" data-gid="' + gid + '" title="' + esc(t('OperatorDrag')) + '">' +
          ICON_OPERATOR + '<span>' + esc(label) + '</span></button>';
      }).join('') : '<span class="none">' + esc(t('OperatorsNone')) + '</span>';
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

  function tileHtml(h, gid, gcolor) {
    var nm = esc(h.name);
    return '<div class="tile" data-hid="' + h.id + '" data-gid="' + gid + '"' + (gcolor ? ' style="--tcolor:' + esc(gcolor) + '"' : '') + '>' +
      '<div class="tile-top">' +
        '<span class="odot" data-odot="' + esc(toDisplayName(h.name)) + '" role="img" aria-label="' + esc(t('OnlineNo')) + '" title="' + esc(t('OnlineNo')) + '">' + ICON_WARN + '</span>' +
        '<div class="grip" data-grip title="' + esc(t('GripTitle')) + '"><span class="gh">' + ICON_GRIP + '</span><span class="hname">' + nm + '</span></div>' +
        '<span class="heard" data-heard="' + h.id + '" hidden></span>' +
        '<button type="button" class="icon-btn" data-menu aria-haspopup="true" aria-expanded="false" aria-label="' + esc(t('TileMenu')) + ': ' + nm + '" title="' + esc(t('TileMenu')) + '">&#8942;</button>' +
      '</div>' +
      '<div class="tile-actions">' +
        sessHolder('headset', h.id) +
        '<button type="button" class="listen" data-listen="' + h.id + '" aria-pressed="false" aria-label="' + esc(t('Listen')) + ': ' + nm + '">' +
          '<span data-ltext>' + esc(t('Listen')) + '</span><span class="mic-path" data-micpath></span><span class="meter" aria-hidden="true"><i data-meter="' + h.id + '"></i></span>' +
        '</button>' +
      '</div>' +
    '</div>';
  }

  function opsHtml(gid) {
    return '<div class="ops"><span class="ops-label">' + esc(t('OperatorsTitle')) + '</span><div class="ops-list" data-ops="' + gid + '"></div></div>';
  }

  function renderAll(force) {
    if (!force && uiBusy()) { pendingRender = true; return; }
    pendingRender = false;
    var assigned = {};
    groups.forEach(function (g) { g.headsetIds.forEach(function (id) { assigned[id] = true; }); });

    var scoped = !!scopeId;
    document.body.classList.toggle('scoped', scoped);   // hides what a limited operator cannot use
    var html = '';
    groups.forEach(function (g) {
      var members = g.headsetIds.map(headsetById).filter(Boolean)
        .sort(function (a, b) { return a.name.localeCompare(b.name, undefined, { numeric: true, sensitivity: 'base' }); });
      var gn = esc(g.name);
      html += '<section class="block' + (scoped && g.id !== scopeId ? ' other' : '') + '" data-drop="group" data-gid="' + g.id + '" style="--gcolor:' + esc(g.color) + '" aria-label="' + gn + '">' +
        '<div class="block-head">' +
          '<input type="color" value="' + esc(g.color) + '" data-recolor="' + g.id + '" aria-label="' + esc(t('Recolor')) + ': ' + gn + '" title="' + esc(t('Recolor')) + '">' +
          (editingGroup === g.id
            ? '<input type="text" class="gname-edit" maxlength="40" value="' + gn + '" data-gedit="' + g.id + '" aria-label="' + esc(t('Rename')) + '">'
            : '<button type="button" class="gname" data-rename="' + g.id + '" title="' + esc(t('Rename')) + '">' + gn + '</button>') +
          '<button type="button" class="icon-btn del" data-delgroup="' + g.id + '" aria-label="' + esc(t('DeleteGroup')) + ': ' + gn + '" title="' + esc(t('DeleteGroup')) + '">&#10005;</button>' +
        '</div>' +
        opsHtml(g.id) + sessHolder('group', g.id) +
        (scopeId === g.id ? '<button type="button" class="ptt announce" data-target="all" data-announce="1" aria-pressed="false">' + esc(t('Announce')) + '</button>' : '') +
        '<div class="tiles">' + (members.length ? members.map(function (h) { return tileHtml(h, g.id, g.color); }).join('') : '<div class="empty">' + esc(t('BlockEmpty')) + '</div>') + '</div>' +
      '</section>';
    });
    $('blocks').innerHTML = html;

    var pool = headsets.filter(function (h) { return !assigned[h.id]; });
    $('pool-tiles').innerHTML = pool.length ? pool.map(function (h) { return tileHtml(h, 0, ''); }).join('')
      : '<div class="empty">' + esc(headsets.length ? t('PoolEmpty') : t('NoHeadsets')) + '</div>';
    renderOperators();
    updateDynamic();
  }

  // In-place update of everything that changes without a rebuild (talk state, selection, listens, online dots).
  function isMe(o) { return o.voicePath === voice.path(); }
  function remoteOps() { return (serverState.operators || []).filter(function (o) { return !isMe(o); }); }

  // Instant press (ADR-0056): the voice path is kept ready on every headset this page can talk to now (online, push
  // to talk on, in the operator's place), so a press is heard at once.
  function readySync() {
    if (!onlineKnown || !opName) { voice.ready([]); return; }
    voice.ready(headsets.filter(function (h) { return !headsetOffline(h.id) && !serverState.off[h.id] && inScope(h.id); }).map(function (h) { return h.id; }));
  }
  function updateDynamic() {
    readySync();
    link.publish();
    renderLevels();
    // The operator name cannot change while talking.
    var nameLock = !!talk;
    var nameEl = $('op-name');
    if (nameEl.disabled !== nameLock) nameEl.disabled = nameLock;
    $('op-dice').disabled = nameLock;
    var talkKey = talk ? talk.key : '';
    var selKey = targetKey(selected);
    var ops = serverState.operators || [];
    var talkingHeadsets = {};
    ops.forEach(function (o) { (o.headsetIds || []).forEach(function (id) { talkingHeadsets[id] = true; }); });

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
      b.setAttribute('aria-pressed', mine ? 'true' : 'false');
      var label = tg.announce ? t(mine ? 'AnnounceOn' : 'Announce') : t(mine ? 'HoldTalking' : 'HoldToTalk');
      var why = targetOff(tg);
      var empty = tg.type === 'group' && !(groupById(tg.id) && groupById(tg.id).headsetIds.length);
      // Never disable the button of the running talk: its release must still be seen.
      b.disabled = !mine && (empty || !!why);
      b.title = tg.announce ? t('AnnounceTip') : empty ? t('PttEmptyGroup') : why || t('HoldToTalkTip');
      if (b.textContent !== label) b.textContent = label;
    }

    var blocks = document.querySelectorAll('.block');
    for (var bi = 0; bi < blocks.length; bi++) {
      blocks[bi].classList.toggle('selected', selected.type === 'group' && String(selected.id) === blocks[bi].getAttribute('data-gid'));
    }
    var tiles = document.querySelectorAll('.tile');
    for (var ti = 0; ti < tiles.length; ti++) {
      var hid = parseInt(tiles[ti].getAttribute('data-hid'), 10);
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
      lbs[li].hidden = !(l && l.want);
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
    renderSessions();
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
      if (me) meSeen = true;
      parts.push('<span class="op' + (me ? ' me' : '') + '"><i class="rec" aria-hidden="true"></i>' +
        esc(me ? t('StatusYouTalking', o.targetName || '?') : t('StatusTalking', o.operator, o.targetName || '?')) + ' (' + fmtElapsed(o.elapsedSec) + ')</span>');
    });
    if (talk && !meSeen) {
      parts.push('<span class="op me"><i class="rec" aria-hidden="true"></i>' + esc(t('StatusYouTalking', targetLabel(talk.target))) + '</span>');
    }
    var ls = (serverState.listens || []).map(function (x) { return x.name; }).filter(Boolean);
    if (!parts.length) parts.push('<span class="none">' + esc(t('StatusNobody')) + '</span>');
    if (ls.length) parts.push('<span>' + esc(t('StatusListening', ls.join(', '))) + '</span>');
    if (netError) parts.push('<span class="net">' + esc(t('StatusServerDown')) + '</span>');
    var html = parts.join('');
    var el = $('status');
    if (el.getAttribute('data-html') !== html) { el.innerHTML = html; el.setAttribute('data-html', html); }
  }

  function updateBanners() {
    var ann = (serverState.operators || []).filter(function (o) { return o.announce; })[0];
    $('ban-announce').hidden = !ann;
    if (ann) $('ban-announce').textContent = t('AnnounceBanner', ann.operator, ann.targetName || '?');
    $('ban-nomic').hidden = VC.micAvailable();
    var disabled = (serverState.enabled === false) || (cfg.settings && cfg.settings.enabled === false);
    $('ban-disabled').hidden = !disabled;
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

  // ---- page events ----------------------------------------------------------------------------------
  document.addEventListener('click', function (e) {
    var el = e.target;
    if (!el.closest) return;
    var warnDot = el.closest('.odot.warn');
    if (warnDot) { toast(warnDot.title, true); return; }   // a touch screen has no tooltip
    var menuBtn = el.closest('[data-menu]');
    if (menuBtn) { e.stopPropagation(); if (openMenu && openMenu.btn === menuBtn) closeMenu(); else showMenu(menuBtn); return; }
    if (openMenu && !el.closest('.menu')) closeMenu();

    var ren = el.closest('[data-rename]');
    if (ren) { editingGroup = parseInt(ren.getAttribute('data-rename'), 10); pendingRender = false; renderAll(true); focusEdit(); return; }
    var del = el.closest('[data-delgroup]');
    if (del) { deleteGroup(parseInt(del.getAttribute('data-delgroup'), 10)); return; }
    var cs = el.closest('[data-conf-switch]');
    if (cs) { switchConference(cs.getAttribute('data-conf-switch')); return; }
    var jb = el.closest('[data-join]');
    if (jb) { pressJoin(sessTarget(jb.closest('[data-sess]'))); return; }
    if (el.closest('[data-mute]')) { pressMute(); return; }
    if (el.closest('[data-levels-custom]')) { levelsCustom = !levelsCustom; VC.lsSet('vrhm-levels-custom', levelsCustom ? '1' : '0'); renderLevels(); return; }
    var lr = el.closest('[data-level-reset]');
    if (lr) { levelPost({ headsetId: parseInt(lr.getAttribute('data-level-reset'), 10), reset: true }); return; }
    if (el.closest('.tile-levels, .levels')) return;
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
    $('help-text').textContent = t('Help', window.VRHMHotkey.label(cfg.settings && cfg.settings.hotkey));
    renderMic();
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
    $('btn-stopall').addEventListener('click', stopAll);
    $('mic-device').addEventListener('change', onMicDeviceChange);
    fillMicDevices();
    $('btn-newgroup').addEventListener('click', createGroup);
    $('btn-scope-global').addEventListener('click', function () { moveOperator(myDevice(), 0); });
    $('chk-halfduplex').checked = lsGet(HALF_DUPLEX_KEY) === '1';
    // Offline headsets: shown greyed by default; hidden when this browser unticked it.
    $('chk-showoffline').checked = lsGet(SHOW_OFFLINE_KEY) !== '0';
    document.body.classList.toggle('hide-offline', !$('chk-showoffline').checked);
    $('chk-showoffline').addEventListener('change', function () { lsSet(SHOW_OFFLINE_KEY, this.checked ? '1' : '0'); document.body.classList.toggle('hide-offline', !this.checked); });
    $('chk-halfduplex').addEventListener('change', function () { lsSet(HALF_DUPLEX_KEY, this.checked ? '1' : '0'); applyHalfDuplex(); });
    window.CallMode.bind($('call-mode'), { t: t, text: true });
    window.CallMode.onChange(function (here) {
      if (joined) { joined.tail = !here; joined.quietFrom = Date.now(); if (!here) tailArm(); }   // walkie-talkie: a join ends with the answer tail
      if (here) joinTalk();          // phone call: the microphone opens unless muted; walkie-talkie: it closes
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
