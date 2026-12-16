/*
 * vrhm_talk.js - Talk page (push to talk) of VR Headset Manager. See docs/voice-ptt.md.
 *
 * - Operator voice: getUserMedia -> WHIP publish to MediaMTX path ptt/op-<name>, kept open;
 *   the track is only enabled while a talk button is held (or latched).
 * - Headset microphones: POST /api/voice/listen, then WHEP play of mic/<name> in an <audio>.
 * - Groups: blocks editor with Pointer Events drag and drop (mouse, touch, pen), persisted
 *   through /api/voice/groups*.
 * - Remote key: a Stream Deck key down / up (POST /api/voice/remote-ptt) makes this page talk, see the remote section.
 * - Texts: English defaults below, overridden by the Voice.Talk translation group served by
 *   GET /api/voice/config (texts).
 * Plain script, no dependency except vrhm_common.js (VRHM.poll, VRHM.esc); live_events.js is used when present. ASCII only.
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
    OperatorInvalid: 'Enter a name (letters or digits).',
    OperatorNoLetters: 'This name has no usable letter or digit: the voice path will be "operator".',
    MicLabel: 'Microphone',
    MicEnable: 'Enable microphone',
    MicDisable: 'Stop microphone',
    MicOff: 'Microphone off',
    MicConnecting: 'Connecting...',
    MicLive: 'Microphone live',
    MicRetry: 'Reconnecting (try {0})...',
    MicError: 'Microphone error',
    MicDenied: 'Microphone access was refused. Allow it in the browser address bar and try again.',
    MicNotFound: 'No microphone was found on this device.',
    MicFailed: 'The microphone could not be started: {0}',
    MicEnded: 'The microphone was disconnected.',
    NeedMic: 'Enable the microphone first.',
    NeedName: 'Enter your operator name first.',
    OptionsLabel: 'Options',
    LatchLabel: 'Latch mode (press once to talk, again to stop)',
    HalfDuplexLabel: 'Mute Listen while an operator talks (prevents the audio loop)',
    HowlStopped: 'Audio loop detected: Listen is now muted while an operator talks.',
    StopAll: 'STOP ALL',
    StopAllDone: 'Everything stopped.',
    StopAllPartial: 'Stopped, but some headsets did not answer.',
    StatusNobody: 'Nobody is talking.',
    StatusTalking: '{0} talks to {1}',
    StatusYouTalking: 'You are talking to {0}',
    StatusListening: 'Listening: {0}',
    StatusServerDown: 'Server unreachable',
    TargetAll: 'All headsets',
    PttAll: 'Talk to ALL headsets',
    PttAllOn: 'TALKING to ALL headsets',
    PttGroup: 'Talk to {0}',
    PttGroupOn: 'TALKING to {0}',
    PttHeadset: 'Talk',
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
    GripTitle: 'Drag to move. Hold Ctrl while dropping (or long-press on a touch screen) to copy to another group. Drop on Unassigned to remove from the group.',
    TileMenu: 'Groups of this headset',
    TileMenuTitle: 'Member of',
    Listen: 'Listen',
    ListenStarting: 'Starting...',
    ListenOn: 'Listening',
    ListenRemote: 'Hear here',
    ListenTap: 'Tap to play',
    ListenFailed: 'Could not listen to {0}: {1}',
    ListenLost: 'The audio of {0} stopped.',
    TalkFailed: 'Talk failed: {0}',
    TalkPartial: 'Not reached: {0}',
    Disabled: 'Push to talk is disabled in the configuration.',
    ServerError: 'Server error.',
    Saved: 'Saved.',
    ErrGeneric: 'The request failed.',
    Help: 'Hold a talk button (or the {0} key) to talk, release to stop. In latch mode press once to start and again to stop. Drag a headset tile onto another group to move it; hold Ctrl while dropping (or long-press on a touch screen, then drag) to copy it, so a headset can be in several groups. Drop it on Unassigned to remove it from the group. The {0} key talks to the last target you used and is ignored while you type.',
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
  function lsGet(k) { try { return localStorage.getItem(k); } catch (e) { return null; } }
  function lsSet(k, v) { try { localStorage.setItem(k, v); } catch (e) {} }

  var toastTimer = 0;
  function toast(msg, isErr) {
    var el = $('toast');
    el.textContent = msg;
    el.className = 'toast' + (isErr ? ' error' : '');
    el.hidden = false;
    clearTimeout(toastTimer);
    toastTimer = setTimeout(function () { el.hidden = true; }, isErr ? 6000 : 3000);
  }

  // JSON request. Resolves {status, ok, data} for every HTTP answer, rejects on a network error.
  function api(method, url, body, timeoutMs) {
    var ac = (typeof AbortController !== 'undefined') ? new AbortController() : null;
    var to = ac ? setTimeout(function () { ac.abort(); }, timeoutMs || 10000) : 0;
    var init = { method: method, headers: {}, cache: 'no-store' };
    if (body !== undefined) { init.headers['Content-Type'] = 'application/json'; init.body = JSON.stringify(body); }
    if (ac) init.signal = ac.signal;
    return fetch(url, init).then(function (r) {
      return r.text().then(function (tx) {
        var d = null;
        try { d = JSON.parse(tx); } catch (e) {}
        clearTimeout(to);
        return { status: r.status, ok: r.ok, data: (d == null ? {} : d) };
      });
    }, function (err) { clearTimeout(to); throw err; });
  }

  // Same rule as ConvertTo-VoiceOperatorPath (modules/voice_ptt.ps1): accents dropped, lower
  // case, only a-z 0-9 and '-', 32 characters at most, 'operator' when nothing is left.
  function operatorPath(name) {
    var s = String(name || '');
    try { s = s.normalize('NFD').replace(/[\u0300-\u036f]/g, ''); } catch (e) {}
    s = s.toLowerCase().replace(/[^a-z0-9-]+/g, '-').replace(/-{2,}/g, '-').replace(/^-+|-+$/g, '');
    if (s.length > 32) s = s.substring(0, 32).replace(/^-+|-+$/g, '');
    if (!s) s = 'operator';
    return 'ptt/op-' + s;
  }
  // Default operator names of a device that never had one. The number keeps two devices that draw the
  // same name on different voice paths.
  var FUN_NAMES = ['God', 'Zeus', 'Odin', 'Thor', 'Athena', 'Apollo', 'Hermes', 'Poseidon', 'Anubis', 'Merlin', 'Gandalf',
    'The Master', 'The Architect', 'The Oracle', 'The Narrator', 'The Wizard', 'The Boss', 'The Chosen One', 'The Puppet Master', 'The Voice',
    'Big Boss', 'Game Master', 'Dungeon Master', 'Grand Master', 'Supreme Leader', 'Overlord', 'Captain', 'Commander', 'Admiral',
    'Mission Control', 'Ground Control', 'Control Tower', 'Voice From Above', 'Guardian Angel', 'Deus Ex Machina', 'Final Boss', 'Morpheus'];
  function funName(not) {
    var base = String(not || '').replace(/ \d+$/, ''), n;
    do { n = FUN_NAMES[Math.floor(Math.random() * FUN_NAMES.length)]; } while (n === base);
    return n + ' ' + (10 + Math.floor(Math.random() * 90));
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
  var serverState = { operators: [], listens: [], enabled: true, off: {} };
  var netError = false;
  var selected = { type: 'all', id: 0 };   // last selected target (the hotkey talks to it)
  var talk = null;              // {key, target, source}
  var chain = Promise.resolve();            // start/stop requests are sent in order
  var latch = false;
  var holdPointer = false;      // a pointer is held on a talk button: no DOM rebuild
  var pendingRender = false;
  var editingGroup = 0;
  var openMenu = null;
  var mutChain = Promise.resolve();
  var audioCtx = null;

  var palette = ['#3b82f6', '#22c55e', '#f59e0b', '#ef4444', '#a855f7', '#14b8a6', '#ec4899', '#84cc16'];

  function targetKey(tg) { return tg.type === 'all' ? 'all' : tg.type + ':' + tg.id; }
  function groupById(id) { for (var i = 0; i < groups.length; i++) if (groups[i].id === id) return groups[i]; return null; }
  function headsetById(id) { for (var i = 0; i < headsets.length; i++) if (headsets[i].id === id) return headsets[i]; return null; }
  function targetLabel(tg) {
    if (tg.type === 'all') return t('TargetAll');
    if (tg.type === 'group') { var g = groupById(tg.id); return g ? g.name : ('#' + tg.id); }
    var h = headsetById(tg.id); return h ? h.name : ('#' + tg.id);
  }

  // ---- audio context (level meters), created inside a user gesture ---------------------------
  function ensureAudioCtx() {
    try {
      if (!audioCtx) { var AC = window.AudioContext || window.webkitAudioContext; if (AC) audioCtx = new AC(); }
      if (audioCtx && audioCtx.state === 'suspended') audioCtx.resume();
    } catch (e) {}
    return audioCtx;
  }
  ['pointerdown', 'keydown', 'click'].forEach(function (ev) {
    document.addEventListener(ev, function () { if (audioCtx && audioCtx.state === 'suspended') { try { audioCtx.resume(); } catch (e) {} } }, true);
  });

  // ---- WebRTC signalling helpers (WHIP / WHEP) ------------------------------------------------
  function waitIceGathering(pc, maxMs) {
    return new Promise(function (resolve) {
      if (pc.iceGatheringState === 'complete') { resolve(); return; }
      var done = false;
      function fin() { if (!done) { done = true; resolve(); } }
      pc.addEventListener('icegatheringstatechange', function () { if (pc.iceGatheringState === 'complete') fin(); });
      setTimeout(fin, maxMs);
    });
  }
  function webrtcBase(kind) {
    var b = kind === 'whip' ? cfg.whipBaseUrl : cfg.whepBaseUrl;
    if (b) return String(b).replace(/\/+$/, '');
    if (cfg.webrtcPort) return location.protocol + '//' + location.hostname + ':' + cfg.webrtcPort;
    return '';
  }
  var SIGNAL_TIMEOUT_MS = 6000;
  // DELETE of a WHIP/WHEP session resource (Location header); keepalive so it survives a page close.
  function deleteSession(loc) {
    if (!loc) return;
    try { fetch(loc, { method: 'DELETE', keepalive: true }).catch(function () {}); } catch (e) {}
  }
  // POSTs the local offer, resolves {sdp, location} (location = session resource or ''). Rejects with an
  // Error (.status on HTTP errors) and aborts after SIGNAL_TIMEOUT_MS, so the retry paths always run.
  function signal(url, pc) {
    var ac = (typeof AbortController !== 'undefined') ? new AbortController() : null;
    var to = ac ? setTimeout(function () { ac.abort(); }, SIGNAL_TIMEOUT_MS) : 0;
    var p = pc.createOffer().then(function (o) { return pc.setLocalDescription(o); })
      .then(function () { return waitIceGathering(pc, 1200); })
      .then(function () {
        var init = { method: 'POST', headers: { 'Content-Type': 'application/sdp' }, body: pc.localDescription.sdp };
        if (ac) init.signal = ac.signal;
        return fetch(url, init);
      })
      .then(function (res) {
        if (!(res.status === 200 || res.status === 201)) {
          return res.text().then(function (tx) { var e = new Error('HTTP ' + res.status + (tx ? ' ' + tx.substring(0, 120) : '')); e.status = res.status; throw e; });
        }
        var loc = '';
        try { var h = res.headers.get('Location'); if (h) loc = new URL(h, url).href; } catch (e) {}
        return res.text().then(function (sdp) { return { sdp: sdp, location: loc }; });
      });
    p.then(function () { clearTimeout(to); }, function () { clearTimeout(to); });
    return p;
  }

  // ---- microphone publishing (WHIP) -----------------------------------------------------------
  var micStarting = false;
  var mic = { status: 'off', stream: null, track: null, pc: null, location: '', seq: 0, retryN: 0, retryTimer: 0, discTimer: 0, wantLive: false, lastError: '' };

  function micAvailable() { return !!(navigator.mediaDevices && navigator.mediaDevices.getUserMedia); }

  function renderMic() {
    var btn = $('btn-mic'), pill = $('mic-pill'), txt = $('mic-pill-text');
    var on = mic.wantLive;
    btn.textContent = on ? t('MicDisable') : t('MicEnable');
    btn.className = 'btn ' + (on ? '' : 'primary');
    btn.disabled = !micAvailable() && !on;
    $('op-name').disabled = on;
    var cls = 'pill', label = t('MicOff');
    if (mic.status === 'live') { cls += ' live'; label = t('MicLive'); }
    else if (mic.status === 'connecting') { cls += ' wait'; label = t('MicConnecting'); }
    else if (mic.status === 'retry') { cls += ' wait'; label = t('MicRetry', mic.retryN); }
    else if (mic.status === 'error') { cls += ' bad'; label = t('MicError'); }
    pill.className = cls;
    txt.textContent = label;
    pill.title = mic.lastError || '';
  }

  function micClosePc() {
    mic.seq++;
    clearTimeout(mic.discTimer);
    deleteSession(mic.location); mic.location = '';
    if (mic.pc) {
      var pc = mic.pc; mic.pc = null;
      pc.onconnectionstatechange = null;
      try { pc.close(); } catch (e) {}
    }
  }

  function micScheduleRetry(reason) {
    if (!mic.wantLive) return;
    micClosePc();
    clearTimeout(mic.retryTimer);
    mic.lastError = reason || mic.lastError;
    mic.retryN++;
    mic.status = 'retry';
    renderMic();
    var delay = Math.min(15000, 1000 * Math.pow(2, Math.min(mic.retryN - 1, 4)));
    mic.retryTimer = setTimeout(micConnect, delay);
  }

  function micConnect() {
    if (!mic.wantLive || !mic.track) return;
    micClosePc();
    var base = webrtcBase('whip');
    if (!base) { mic.status = 'error'; mic.lastError = 'WebRTC port unknown'; renderMic(); return; }
    var path = operatorPath(opName);
    var url = base + '/' + path + '/whip';
    var pc = new RTCPeerConnection();
    mic.pc = pc;
    var my = ++mic.seq;
    if (mic.status !== 'retry') mic.status = 'connecting';
    renderMic();
    pc.addTransceiver(mic.track, { direction: 'sendonly', streams: [mic.stream] });
    pc.onconnectionstatechange = function () {
      if (my !== mic.seq) return;
      var s = pc.connectionState;
      if (s === 'connected') { clearTimeout(mic.discTimer); mic.status = 'live'; mic.retryN = 0; mic.lastError = ''; renderMic(); }
      else if (s === 'failed' || s === 'closed') { micScheduleRetry('connection ' + s); }
      else if (s === 'disconnected') {
        clearTimeout(mic.discTimer);
        mic.discTimer = setTimeout(function () { if (my === mic.seq && pc.connectionState === 'disconnected') micScheduleRetry('connection lost'); }, 3000);
      }
    };
    signal(url, pc).then(function (r) {
      if (my !== mic.seq) { deleteSession(r.location); return null; }
      mic.location = r.location;
      return pc.setRemoteDescription({ type: 'answer', sdp: r.sdp });
    }).catch(function (err) {
      if (my !== mic.seq) return;
      micScheduleRetry(String(err && err.message || err));
    });
  }

  function micEnable() {
    if (!micAvailable()) { updateBanners(); toast(t('NoMicTitle'), true); return; }
    if (micStarting || mic.wantLive) return;
    var name = $('op-name').value.trim();
    if (!name) { $('op-name').classList.add('invalid'); $('op-name').focus(); toast(t('NeedName'), true); return; }
    saveOperator();
    ensureAudioCtx();
    micStarting = true;
    mic.status = 'connecting'; mic.lastError = ''; renderMic();
    navigator.mediaDevices.getUserMedia({ audio: micConstraints(), video: false })
      .then(function (stream) {
        micStarting = false;
        if (mic.stream) { mic.stream.getTracks().forEach(function (tr) { try { tr.onended = null; tr.stop(); } catch (e) {} }); }
        mic.stream = stream;
        mic.track = stream.getAudioTracks()[0];
        mic.track.enabled = !!talk;
        mic.track.onended = function () {
          toast(t('MicEnded'), true);
          micDisable();
        };
        mic.wantLive = true;
        mic.retryN = 0;
        micMeterAttach(stream);
        fillMicDevices();
        micConnect();
      })
      .catch(function (err) {
        micStarting = false;
        mic.status = 'error';
        var n = err && err.name;
        mic.lastError = (n === 'NotAllowedError' || n === 'SecurityError') ? t('MicDenied') : (n === 'NotFoundError' ? t('MicNotFound') : t('MicFailed', (err && err.message) || n));
        renderMic();
        toast(mic.lastError, true);
      });
  }

  function micDisable() {
    if (talk) stopTalk();
    mic.wantLive = false;
    clearTimeout(mic.retryTimer);
    micClosePc();
    if (mic.stream) { mic.stream.getTracks().forEach(function (tr) { try { tr.onended = null; tr.stop(); } catch (e) {} }); }
    mic.stream = null; mic.track = null; mic.status = 'off'; mic.retryN = 0;
    micMeterDetach();
    renderMic();
  }

  // ---- operator microphone level meter, ON AIR, device picker -----------------------------------
  // The meter analyses a CLONE of the microphone track: the published track is disabled while not
  // talking (silence is sent), the clone stays enabled so the operator always sees the level.
  var MIC_SILENT_RMS = 0.01;          // below this RMS (about -40 dBFS) the microphone counts as silent
  var MIC_SILENT_WARN_MS = 2500;      // talking with a silent microphone this long shows the warning
  var micMeter = { analyser: null, buf: null, src: null, clone: null, raf: 0, last: 0, silentSince: 0, level: 0 };

  function micConstraints() {
    var c = { echoCancellation: true, noiseSuppression: true, autoGainControl: true };
    var dev = lsGet('vrhm-talk-micdevice') || '';
    if (dev) c.deviceId = { exact: dev };
    return c;
  }

  function micMeterAttach(stream) {
    micMeterDetach();
    var ctx = ensureAudioCtx();
    if (!ctx || !stream) return;
    try {
      micMeter.clone = stream.clone();   // a copy keeps enabled=false of the idle microphone: switch it on (it only feeds the meter)
      micMeter.clone.getAudioTracks().forEach(function (tr) { tr.enabled = true; });
      micMeter.src = ctx.createMediaStreamSource(micMeter.clone);
      micMeter.analyser = ctx.createAnalyser();
      micMeter.analyser.fftSize = 1024;
      micMeter.buf = new Uint8Array(micMeter.analyser.fftSize);
      micMeter.src.connect(micMeter.analyser);
      micMeter.silentSince = 0;
      micMeter.raf = requestAnimationFrame(micMeterFrame);
    } catch (e) { micMeterDetach(); }
  }

  function micMeterDetach() {
    if (micMeter.raf) cancelAnimationFrame(micMeter.raf);
    try { if (micMeter.src) micMeter.src.disconnect(); } catch (e) {}
    if (micMeter.clone) micMeter.clone.getTracks().forEach(function (tr) { try { tr.stop(); } catch (e) {} });
    micMeter.analyser = null; micMeter.buf = null; micMeter.src = null; micMeter.clone = null; micMeter.raf = 0; micMeter.silentSince = 0; micMeter.level = 0;
    renderMicMeter(0);
    var w = $('mic-silent'); if (w) w.hidden = true;
  }

  function micMeterFrame(ts) {
    micMeter.raf = 0;
    if (!micMeter.analyser) return;
    if (ts - micMeter.last >= 50) {
      micMeter.last = ts;
      micMeter.analyser.getByteTimeDomainData(micMeter.buf);
      var sum = 0;
      for (var i = 0; i < micMeter.buf.length; i++) { var v = (micMeter.buf[i] - 128) / 128; sum += v * v; }
      var rms = Math.sqrt(sum / micMeter.buf.length);
      // dB-like scale: -60 dBFS = empty bar, 0 dBFS = full
      var db = rms > 0 ? 20 * Math.log10(rms) : -100;
      var level = Math.max(0, Math.min(1, (db + 60) / 60));
      micMeter.level = level;
      renderMicMeter(level);
      // silent microphone while talking: muted mic, wrong device or input level at zero
      var now = Date.now();
      if (talk && rms < MIC_SILENT_RMS) { if (!micMeter.silentSince) micMeter.silentSince = now; }
      else micMeter.silentSince = 0;
      var warn = !!(talk && micMeter.silentSince && now - micMeter.silentSince >= MIC_SILENT_WARN_MS);
      var w = $('mic-silent'); if (w && w.hidden === warn) w.hidden = !warn;
    }
    micMeter.raf = requestAnimationFrame(micMeterFrame);
  }

  function renderMicMeter(level) {
    var bar = $('mic-meter'), wrap = $('mic-meter-wrap'), air = $('onair');
    if (bar) bar.style.width = Math.round(level * 100) + '%';
    if (wrap) { wrap.setAttribute('aria-valuenow', String(Math.round(level * 100))); wrap.classList.toggle('dim', !talk); }
    if (air) air.classList.toggle('on', !!talk && mic.status === 'live');
  }

  // Lists the audio inputs (labels appear once the microphone was allowed) and keeps the saved choice.
  function fillMicDevices() {
    var sel = $('mic-device');
    if (!sel || !navigator.mediaDevices || !navigator.mediaDevices.enumerateDevices) { if (sel) sel.hidden = true; return; }
    navigator.mediaDevices.enumerateDevices().then(function (list) {
      var saved = lsGet('vrhm-talk-micdevice') || '';
      var cur = (mic.track && mic.track.getSettings) ? (mic.track.getSettings().deviceId || '') : '';
      var html = '<option value="">' + esc(t('MicDeviceDefault')) + '</option>';
      var n = 0;
      list.forEach(function (d) {
        if (d.kind !== 'audioinput' || !d.deviceId || d.deviceId === 'default' || d.deviceId === 'communications') return;
        n++;
        html += '<option value="' + esc(d.deviceId) + '">' + esc(d.label || (t('MicDeviceLabel') + ' ' + n)) + '</option>';
      });
      sel.innerHTML = html;
      sel.value = saved && list.some(function (d) { return d.deviceId === saved; }) ? saved : '';
      if (!saved && cur) sel.title = t('MicDeviceLabel');
    }).catch(function () {});
  }

  // A device change while the microphone is on: reopen it on the new device (the WHIP session is rebuilt).
  function onMicDeviceChange() {
    lsSet('vrhm-talk-micdevice', $('mic-device').value || '');
    if (!mic.wantLive) return;
    var wasTalking = talk;
    if (wasTalking) stopTalk();
    micDisable();
    micEnable();
  }

  // ---- delivery feedback: which target headsets really hear the operator -----------------------
  var delivery = { timer: 0, busy: false, byId: {}, heardAt: {}, summary: null };
  var DELIVERY_POLL_MS = 500, HEARD_HOLD_MS = 1500;   // a pause between words is not "not heard"

  function deliveryTick() {
    delivery.timer = 0;
    if (!talk || !opName) { deliveryClear(); return; }
    if (!delivery.busy) {
      delivery.busy = true;
      api('GET', '/api/voice/delivery?operator=' + encodeURIComponent(opName), undefined, 3000).then(function (r) {
        delivery.busy = false;
        if (!talk) { deliveryClear(); return; }
        var d = r.data || {};
        if (!r.ok || !d.ok || !d.active) return;
        var by = {};
        var now = Date.now();
        (d.headsets || []).forEach(function (h) {
          if (h.status === 'heard') delivery.heardAt[h.headsetId] = now;
          else if (h.status === 'silent' && now - (delivery.heardAt[h.headsetId] || 0) < HEARD_HOLD_MS) {
            h.status = 'heard';
            if (d.summary) { d.summary.heard++; d.summary.silent--; }
          }
          by[h.headsetId] = h;
        });
        delivery.byId = by; delivery.summary = d.summary || null;
        renderDelivery();
      }).catch(function () { delivery.busy = false; });
    }
    delivery.timer = setTimeout(deliveryTick, DELIVERY_POLL_MS);
  }
  function deliveryStart() { if (!delivery.timer) delivery.timer = setTimeout(deliveryTick, 300); }
  function deliveryClear() {
    if (delivery.timer) { clearTimeout(delivery.timer); delivery.timer = 0; }
    delivery.byId = {}; delivery.heardAt = {}; delivery.summary = null;
    renderDelivery();
  }
  function heardInfo(status) {
    switch (status) {
      case 'heard': return { cls: 'ok', txt: t('HeardYes') };
      case 'silent': return { cls: 'warn', txt: t('HeardSilent') };
      case 'waiting': return { cls: 'warn', txt: t('HeardWaiting') };
      case 'novoice': return { cls: 'bad', txt: t('HeardNoVoice') };
      default: return { cls: 'bad', txt: t('HeardNo') };
    }
  }
  function renderDelivery() {
    var els = document.querySelectorAll('[data-heard]');
    for (var i = 0; i < els.length; i++) {
      var h = delivery.byId[parseInt(els[i].getAttribute('data-heard'), 10)];
      if (!h) { if (!els[i].hidden) els[i].hidden = true; continue; }
      var info = heardInfo(h.status);
      var cls = 'heard ' + info.cls;
      if (els[i].className !== cls) els[i].className = cls;
      if (els[i].textContent !== info.txt) els[i].textContent = info.txt;
      els[i].title = h.error || (h.levelDb != null ? (h.levelDb + ' dBFS') : '');
      els[i].hidden = false;
    }
    var sum = $('heard-sum');
    if (!sum) return;
    var s = delivery.summary;
    if (!s || !s.total) { sum.textContent = ''; sum.className = 'heard-sum'; return; }
    sum.textContent = t('HeardSummary', s.heard, s.total);
    sum.className = 'heard-sum ' + (s.heard === s.total ? 'ok' : (s.heard ? '' : 'bad'));
  }

  // ---- talk (PTT) -----------------------------------------------------------------------------
  // Reason why a target cannot be talked to (push to talk switched off on its headsets), else ''.
  function targetOff(tg) {
    if (tg.type === 'headset') return serverState.off[tg.id] ? t('PttOffTitle') : '';
    var g = tg.type === 'group' ? groupById(tg.id) : null;
    return (g && g.headsetIds.length && g.headsetIds.every(function (id) { return serverState.off[id]; })) ? t('PttOffGroup') : '';
  }
  function setHeadsetPtt(hid, on) {
    if (on) delete serverState.off[hid]; else serverState.off[hid] = true;
    updateDynamic();
    api('POST', '/api/voice/enabled', { headsetId: hid, enabled: on }, 10000).then(function (r) {
      if (reportApi(r)) { if (r.data.applied) toast(t('Saved')); else toast(t('PttSwitchLater') + (r.data.error ? ' ' + r.data.error : ''), true); }
      return pollState();
    }).catch(function () { toast(t('ErrGeneric'), true); });
  }

  // v2: every browser starts again from the safe default (guard on).
  var HALF_DUPLEX_KEY = 'vrhm-talk-halfduplex-v2';
  function setTrackEnabled(on) { if (mic.track) mic.track.enabled = !!on; }

  // Audio loop guard. Operator voice -> headset speaker -> headset microphone -> Listen -> PC speakers
  // -> operator microphone howls, so Listen is silent while an operator talks and until the end of
  // the voice has come back through the Listen delay: every Listen for this page's own talk, the
  // headsets talked to for the talk of another operator (that operator may sit in the same room).
  var LISTEN_TAIL_MS = 1200, OTHER_TALK_HOLD_MS = 2000;   // the state of the others is read once a second
  var duplex = { talking: false, endedAt: 0, others: {} };
  function listenMuted(hid) {
    if (!$('chk-halfduplex').checked) return false;
    var now = Date.now();
    return !!talk || now - duplex.endedAt < LISTEN_TAIL_MS || now < (duplex.others[hid] || 0);
  }
  function applyHalfDuplex() {
    if (talk) duplex.talking = true;
    else if (duplex.talking) {
      duplex.talking = false; duplex.endedAt = Date.now();
      setTimeout(applyHalfDuplex, LISTEN_TAIL_MS + 20);
    }
    Object.keys(listens).forEach(function (k) { var l = listens[k]; if (l.audio) l.audio.muted = listenMuted(k); });
  }
  function noteOtherTalks() {
    remoteOps().forEach(function (o) { (o.headsetIds || []).forEach(function (id) { duplex.others[id] = Date.now() + OTHER_TALK_HOLD_MS; }); });
    applyHalfDuplex();
  }

  // Safety net when the guard is unchecked: a steady narrow peak, or a saturated Listen, while a voice
  // plays on that headset is a howl. st keeps { since, bin } between two calls; power = linear spectrum.
  var HOWL_MS = 600, HOWL_SHARE = 0.7, HOWL_MIN_POWER = 1e-5, HOWL_MIN_BIN = 3, HOWL_LOUD_RMS = 0.4;
  function howlStep(st, power, rms, now) {
    var total = 0, best = HOWL_MIN_BIN, i;
    for (i = HOWL_MIN_BIN; i < power.length; i++) { total += power[i]; if (power[i] > power[best]) best = i; }
    var peak = (power[best - 1] || 0) + power[best] + (power[best + 1] || 0);
    var narrow = power[best] > HOWL_MIN_POWER && peak / total > HOWL_SHARE;
    if (!narrow && rms < HOWL_LOUD_RMS) { st.since = 0; return false; }
    if (!st.since || (narrow && rms < HOWL_LOUD_RMS && Math.abs(best - st.bin) > 1)) { st.since = now; st.bin = best; return false; }
    return now - st.since >= HOWL_MS;
  }
  function howlCheck(hid, l, rms) {
    if (l.audio.muted || !(talk || Date.now() < (duplex.others[hid] || 0))) { l.howl = null; return; }
    if (!l.freq) l.freq = new Float32Array(l.analyser.frequencyBinCount);
    l.analyser.getFloatFrequencyData(l.freq);
    var power = new Float32Array(l.freq.length);
    for (var i = 0; i < power.length; i++) power[i] = Math.pow(10, l.freq[i] / 10);
    if (!l.howl) l.howl = { since: 0, bin: 0 };
    if (!howlStep(l.howl, power, rms, Date.now())) return;
    l.howl = null;
    $('chk-halfduplex').checked = true; lsSet(HALF_DUPLEX_KEY, '1');
    applyHalfDuplex();
    toast(t('HowlStopped'), true);
  }

  function selectTarget(tg) { selected = { type: tg.type, id: tg.id || 0 }; updateDynamic(); }

  function startTalk(target, source) {
    if (!micAvailable() && !mic.stream) { toast(t('NoMicTitle'), true); return; }
    if (!mic.stream) { toast(t('NeedMic'), true); return; }
    if (!opName) { toast(t('NeedName'), true); return; }
    var key = targetKey(target);
    if (talk && talk.key === key) return;
    var offWhy = targetOff(target);
    if (offWhy) { toast(offWhy, true); return; }
    selectTarget(target);
    var mine = { key: key, target: { type: target.type, id: target.id || 0 }, source: source };
    talk = mine;
    setTrackEnabled(true);
    applyHalfDuplex();
    updateDynamic();
    deliveryStart();
    var body = { operator: opName, target: mine.target };
    chain = chain.then(function () { return api('POST', '/api/voice/ptt/start', body, 8000); }).then(function (r) {
      if (talk !== mine) {
        // released, stopped by STOP ALL or switched meanwhile. A switch is followed by its own start; in the other
        // cases make sure the headsets this late start reached are stopped again.
        if (!talk) { sendStop(mine.target); }
        return;
      }
      var d = r.data || {};
      if (r.status === 409) { toast(d.error || t('Disabled'), true); abortTalk(mine); return; }
      if (!r.ok || !d.ok) { toast(t('TalkFailed', d.error || t('ErrGeneric')), true); abortTalk(mine); return; }
      var failed = (d.results || []).filter(function (x) { return !x.ok; });
      if (failed.length) toast(t('TalkPartial', failed.map(function (x) { return x.name || x.headsetId; }).join(', ')), true);
    }).catch(function () {
      // timeout or network error: the server may still be starting headsets, stop them (now and once more later)
      if (talk === mine) { toast(t('TalkFailed', t('ErrGeneric')), true); abortTalk(mine); }
      else if (!talk) { sendStop(mine.target); delayedStop(mine.target); }
    });
  }

  // A start that failed: stop locally and tell the server (it may still hold the previous target).
  function abortTalk(mine) {
    if (talk !== mine) return;
    talk = null;
    setTrackEnabled(false);
    applyHalfDuplex();
    updateDynamic();
    deliveryClear();
    sendStop(mine.target);
    delayedStop(mine.target);
    if (pendingRender) { pendingRender = false; renderAll(); }
  }

  // A second stop 2 s later, only when the operator is not talking again by then.
  function delayedStop(target) {
    setTimeout(function () { if (!talk) sendStop(target); }, 2000);
  }

  var stopPending = null;   // a stop not answered yet, for a page that closes meanwhile
  function sendStop(target) {
    var body = { operator: opName, target: target };
    stopPending = target;
    chain = chain.then(function () { return api('POST', '/api/voice/ptt/stop', body, 8000); }).catch(function () {})
      .then(function () { if (stopPending === target) stopPending = null; });
  }

  function stopTalk() {
    if (!talk) return;
    var cur = talk;
    talk = null;
    setTrackEnabled(false);
    applyHalfDuplex();
    updateDynamic();
    deliveryClear();
    sendStop(cur.target);
  }

  // Press and release as seen from a button or a key. source: 'pointer' | 'key'.
  function pttDown(target, source) {
    selectTarget(target);
    if (latch) {
      if (talk && talk.key === targetKey(target)) stopTalk(); else startTalk(target, 'latch');
      return;
    }
    startTalk(target, source);
  }
  function pttUp(target, source) {
    if (latch) return;
    if (talk && talk.key === targetKey(target) && talk.source === source) stopTalk();
  }

  function targetOfButton(btn) {
    var type = btn.getAttribute('data-target-type') || btn.getAttribute('data-target');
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
    ensureAudioCtx();
    heldBtn = btn; heldId = e.pointerId;
    holdPointer = !latch;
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
  function isHotkey(e) {
    var hk = String((cfg.settings && cfg.settings.hotkey) || 'Space');
    if (hk.toLowerCase() === 'space') return e.code === 'Space' || e.key === ' ';
    return e.key === hk || e.code === hk || String(e.key).toLowerCase() === hk.toLowerCase();
  }
  var keyHeld = null;
  document.addEventListener('keydown', function (e) {
    if (e.key === 'Escape') { cancelDrag(); closeMenu(); return; }
    if (e.ctrlKey || e.altKey || e.metaKey) return;
    if (isTyping(e.target)) return;
    var target = null;
    if (isHotkey(e)) target = selected;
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
    if (!latch && talk && talk.source === 'key') stopTalk();
  });
  // Losing focus or hiding the page releases a held (non latched) talk: a stuck open microphone is worse than a cut word.
  // Focus loss releases a held talk only: a latched talk keeps going (the operator may be in another app).
  // A hidden tab or a closing page stops everything, latched or not.
  function resetHeld() {
    heldBtn = null; heldId = null; holdPointer = false; keyHeld = null;
    if (pendingRender) { pendingRender = false; renderAll(); }
  }
  window.addEventListener('blur', function () {
    if (talk && talk.source !== 'latch' && talk.source !== 'remote') stopTalk();   // a remote (Stream Deck) talk keeps going: the operator is at the deck, not in this window
    resetHeld();
  });
  document.addEventListener('visibilitychange', function () {
    if (!document.hidden) return;
    if (talk && talk.source !== 'remote') stopTalk();   // remote talk: guarded by remoteGuard (key up, max duration, lost link)
    resetHeld();
  });
  window.addEventListener('pagehide', function () {
    var tg = talk ? talk.target : stopPending;
    if (tg && navigator.sendBeacon) {
      try { navigator.sendBeacon('/api/voice/ptt/stop', new Blob([JSON.stringify({ operator: opName, target: tg })], { type: 'application/json' })); } catch (e) {}
    }
    talk = null;
    setTrackEnabled(false);
    deleteSession(mic.location);
    Object.keys(listens).forEach(function (k) { deleteSession(listens[k].location); });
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
  var REMOTE_FIRST_READ_MS = 2000;   // first read after load: nothing older than this is replayed
  var REMOTE_LEASE_MS = 5000;        // held, and no heartbeat of the holdId for this long: release
  var REMOTE_LINK_LOST_MS = 7000;    // held, and every read failed for this long: release
  var REMOTE_NUDGE_MIN_MS = 250;     // at most 4 nudge-triggered reads per second
  var maxTalkSec = 600;              // PTT maximum duration, refreshed from /api/voice/state
  var pageId = ('000000000' + Date.now().toString(36)).slice(-9) + Math.random().toString(36).slice(2, 8);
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
    if (cmd.action !== 'down' || cmd.ageMs > REMOTE_MAX_AGE_MS) return;
    if (!remoteIsOwner()) return;                     // another page with this operator name answers
    var tg = cmd.target || {};
    if (tg.type !== 'all' && tg.type !== 'group' && tg.type !== 'headset') return;
    if (talk && talk.source !== 'remote') return;     // a local press wins
    startTalk({ type: tg.type, id: tg.type === 'all' ? 0 : (parseInt(tg.id, 10) || 0) }, 'remote');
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
  var listens = {};   // headsetId -> {want, status:'starting'|'on', micPath, audio, pc, ctxSrc, analyser, buf, retryN, retryTimer, seq, missing, blocked}

  function listenTeardownMedia(l) {
    l.seq = (l.seq || 0) + 1;
    clearTimeout(l.retryTimer);
    deleteSession(l.location); l.location = '';
    if (l.pc) { var pc = l.pc; l.pc = null; pc.ontrack = null; pc.onconnectionstatechange = null; try { pc.close(); } catch (e) {} }
    if (l.ctxSrc) { try { l.ctxSrc.disconnect(); } catch (e) {} l.ctxSrc = null; }
    l.analyser = null;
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
    var base = webrtcBase('whep');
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
      l.audio.muted = listenMuted(hid);
      var p = l.audio.play();
      l.blocked = false;
      if (p && p.catch) p.catch(function () { l.blocked = true; updateDynamic(); });
      var ctx = ensureAudioCtx();
      if (ctx) {
        try {
          l.ctxSrc = ctx.createMediaStreamSource(stream);
          l.analyser = ctx.createAnalyser();
          l.analyser.fftSize = 512;
          l.buf = new Uint8Array(l.analyser.fftSize);
          l.ctxSrc.connect(l.analyser);   // not connected to the output: the <audio> element plays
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
    signal(base + '/' + encodeURI(l.micPath) + '/whep', pc).then(function (r) {
      if (my !== l.seq) { deleteSession(r.location); return null; }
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
    ensureAudioCtx();
    var l = listens[hid];
    var h = headsetById(hid);
    var hname = h ? h.name : ('#' + hid);
    if (l && l.want) {
      if (l.pendingStart) return;
      if (l.blocked && l.audio) { l.blocked = false; try { l.audio.play(); } catch (e) {} updateDynamic(); return; }
      listenStopLocal(hid);
      api('POST', '/api/voice/listen', { headsetId: hid, on: false }, 15000).catch(function () {});
      return;
    }
    var srv = serverListenFor(hid);
    if (srv && srv.micPath) { listenAttach(hid, srv.micPath); return; }   // someone else started it: just hear it here
    l = listens[hid] = { want: true, status: 'starting', pendingStart: true };
    updateDynamic();
    api('POST', '/api/voice/listen', { headsetId: hid, on: true }, 40000).then(function (r) {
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
          if (l.audio) howlCheck(k, l, rms);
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
      var m = {};
      if (r.ok && Array.isArray(r.data)) r.data.forEach(function (x) { if (x && x.display_name && x.adb) m[x.display_name] = true; });
      online = m;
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

  // Moves or copies a headset tile. from = 0 for the pool. dest = {kind:'pool'} or {kind:'group', gid}.
  function dropHeadset(hid, from, dest, copy) {
    var ops = [];
    if (dest.kind === 'pool') {
      if (!from) return;
      ops.push([from, 'remove']);
    } else {
      if (dest.gid === from) return;
      var g = groupById(dest.gid);
      if (!g) return;
      if (g.headsetIds.indexOf(hid) < 0) ops.push([dest.gid, 'add']);
      if (!copy && from) ops.push([from, 'remove']);
    }
    // optimistic local update, then the server (added first, removed second: a failure never loses the headset)
    ops.forEach(function (o) {
      var gg = groupById(o[0]); if (!gg) return;
      var i = gg.headsetIds.indexOf(hid);
      if (o[1] === 'add' && i < 0) gg.headsetIds.push(hid);
      if (o[1] === 'remove' && i >= 0) gg.headsetIds.splice(i, 1);
    });
    renderAll();
    applyMemberOps(hid, ops);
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
  var ICON_GRIP = '<svg class="gicon" width="14" height="14" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><circle cx="9" cy="6" r="1.7"/><circle cx="15" cy="6" r="1.7"/><circle cx="9" cy="12" r="1.7"/><circle cx="15" cy="12" r="1.7"/><circle cx="9" cy="18" r="1.7"/><circle cx="15" cy="18" r="1.7"/></svg>';

  function uiBusy() {
    return !!(drag && drag.active) || holdPointer || editingGroup || openMenu || (talk && talk.source === 'pointer');
  }

  function tileHtml(h, gid, gcolor) {
    var nm = esc(h.name);
    return '<div class="tile" data-hid="' + h.id + '" data-gid="' + gid + '"' + (gcolor ? ' style="--tcolor:' + esc(gcolor) + '"' : '') + '>' +
      '<div class="tile-top">' +
        '<span class="odot" data-odot="' + esc(toDisplayName(h.name)) + '" title="' + esc(t('OnlineNo')) + '"></span>' +
        '<div class="grip" data-grip title="' + esc(t('GripTitle')) + '"><span class="gh">' + ICON_GRIP + '</span><span class="hname">' + nm + '</span></div>' +
        '<span class="heard" data-heard="' + h.id + '" hidden></span>' +
        '<button type="button" class="icon-btn" data-menu aria-haspopup="true" aria-expanded="false" aria-label="' + esc(t('TileMenu')) + ': ' + nm + '" title="' + esc(t('TileMenu')) + '">&#8942;</button>' +
      '</div>' +
      '<div class="tile-actions">' +
        '<button type="button" class="ptt mini" data-target-type="headset" data-target-id="' + h.id + '" aria-pressed="false">' + esc(t('PttHeadset')) + '</button>' +
        '<button type="button" class="listen" data-listen="' + h.id + '" aria-pressed="false" aria-label="' + esc(t('Listen')) + ': ' + nm + '">' +
          '<span data-ltext>' + esc(t('Listen')) + '</span><span class="meter" aria-hidden="true"><i data-meter="' + h.id + '"></i></span>' +
        '</button>' +
      '</div>' +
    '</div>';
  }

  function renderAll(force) {
    if (!force && uiBusy()) { pendingRender = true; return; }
    pendingRender = false;
    var assigned = {};
    groups.forEach(function (g) { g.headsetIds.forEach(function (id) { assigned[id] = true; }); });

    var html = '';
    groups.forEach(function (g) {
      var members = g.headsetIds.map(headsetById).filter(Boolean)
        .sort(function (a, b) { return a.name.localeCompare(b.name, undefined, { numeric: true, sensitivity: 'base' }); });
      var gn = esc(g.name);
      html += '<section class="block" data-drop="group" data-gid="' + g.id + '" style="--gcolor:' + esc(g.color) + '" aria-label="' + gn + '">' +
        '<div class="block-head">' +
          '<input type="color" value="' + esc(g.color) + '" data-recolor="' + g.id + '" aria-label="' + esc(t('Recolor')) + ': ' + gn + '" title="' + esc(t('Recolor')) + '">' +
          (editingGroup === g.id
            ? '<input type="text" class="gname-edit" maxlength="40" value="' + gn + '" data-gedit="' + g.id + '" aria-label="' + esc(t('Rename')) + '">'
            : '<button type="button" class="gname" data-rename="' + g.id + '" title="' + esc(t('Rename')) + '">' + gn + '</button>') +
          '<button type="button" class="icon-btn del" data-delgroup="' + g.id + '" aria-label="' + esc(t('DeleteGroup')) + ': ' + gn + '" title="' + esc(t('DeleteGroup')) + '">&#10005;</button>' +
        '</div>' +
        '<button type="button" class="ptt" data-target-type="group" data-target-id="' + g.id + '" aria-pressed="false"' + (members.length ? '' : ' disabled title="' + esc(t('PttEmptyGroup')) + '"') + '>' + esc(t('PttGroup', g.name)) + '</button>' +
        '<div class="tiles">' + (members.length ? members.map(function (h) { return tileHtml(h, g.id, g.color); }).join('') : '<div class="empty">' + esc(t('BlockEmpty')) + '</div>') + '</div>' +
      '</section>';
    });
    $('blocks').innerHTML = html;

    var pool = headsets.filter(function (h) { return !assigned[h.id]; });
    $('pool-tiles').innerHTML = pool.length ? pool.map(function (h) { return tileHtml(h, 0, ''); }).join('')
      : '<div class="empty">' + esc(headsets.length ? t('PoolEmpty') : t('NoHeadsets')) + '</div>';
    updateDynamic();
  }

  // In-place update of everything that changes without a rebuild (talk state, selection, listens, online dots).
  function remoteOps() { return (serverState.operators || []).filter(function (o) { return o.operator !== opName; }); }

  function updateDynamic() {
    // The operator name cannot change while talking or while the microphone is published.
    var nameLock = !!(mic.wantLive || talk);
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
          if (o.operator === opName) continue;
          if (tg.type === 'all') { if (o.targetType === 'all') remote = true; }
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
      var label;
      if (tg.type === 'all') label = t(mine ? 'PttAllOn' : 'PttAll');
      else if (tg.type === 'group') { var gg = groupById(tg.id); label = gg ? t(mine ? 'PttGroupOn' : 'PttGroup', gg.name) : '?'; }
      else label = t(mine ? 'PttHeadsetOn' : (serverState.off[tg.id] ? 'PttOff' : 'PttHeadset'));
      var why = targetOff(tg);
      var empty = tg.type === 'group' && !(groupById(tg.id) && groupById(tg.id).headsetIds.length);
      // Never disable the button of the running talk: its release must still be seen.
      b.disabled = !mine && (empty || !!why);
      b.title = empty ? t('PttEmptyGroup') : why;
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
      var dot = tiles[ti].querySelector('[data-odot]');
      if (dot) {
        var on = !!online[dot.getAttribute('data-odot')];
        dot.classList.toggle('on', on);
        dot.title = on ? t('OnlineYes') : t('OnlineNo');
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
        else { cls += ' on'; txt = l.blocked ? t('ListenTap') : t('ListenOn'); }
      } else if (srv) { cls += ' remote'; txt = t('ListenRemote'); }
      lbs[li].className = cls;
      lbs[li].setAttribute('aria-pressed', pressed);
      var tx = lbs[li].querySelector('[data-ltext]');
      if (tx && tx.textContent !== txt) tx.textContent = txt;
    }
    renderStatus();
    renderMicMeter(micMeter.level);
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
      var me = o.operator === opName;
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
    $('ban-nomic').hidden = micAvailable();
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
      serverState = { enabled: r.data.enabled !== false, operators: r.data.operators || [], listens: r.data.listens || [], off: off };
      if (r.data.maxTalkSec > 0) maxTalkSec = r.data.maxTalkSec;
      // a local listen whose server side ended (headset gone, scrcpy died, other operator stopped it)
      Object.keys(listens).forEach(function (k) {
        var l = listens[k];
        if (!l.want || l.pendingStart) return;
        if (serverListenFor(parseInt(k, 10))) { l.missing = 0; return; }
        l.missing = (l.missing || 0) + 1;
        if (l.missing >= 3) {
          var h = headsetById(parseInt(k, 10));
          listenStopLocal(parseInt(k, 10));
          toast(t('ListenLost', h ? h.name : ('#' + k)), true);
        }
      });
      noteOtherTalks();
      updateBanners();
      updateDynamic();
    }, function (err) { netError = true; renderStatus(); throw err; });
  }

  // ---- drag and drop (Pointer Events: mouse, touch, pen) -----------------------------------------
  var LONG_PRESS_MS = 450, DRAG_THRESHOLD = 6;
  var drag = null;
  var scrollTimer = 0;

  function dropElAt(x, y) {
    var el = document.elementFromPoint(x, y);
    return el && el.closest ? el.closest('[data-drop]') : null;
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
    if (drag.grip) { drag.grip.classList.remove('copy-armed'); try { drag.grip.releasePointerCapture(drag.pid); } catch (e) {} }
    setDropHighlight(null);
    drag = null;
    if (pendingRender) renderAll();
  }
  function cancelDrag() { endDrag(); }

  document.addEventListener('pointerdown', function (e) {
    var grip = e.target.closest && e.target.closest('[data-grip]');
    if (!grip || drag) return;
    if (e.pointerType === 'mouse' && e.button !== 0) return;
    var tile = grip.closest('.tile');
    var h = headsetById(parseInt(tile.getAttribute('data-hid'), 10));
    drag = { id: parseInt(tile.getAttribute('data-hid'), 10), from: parseInt(tile.getAttribute('data-gid'), 10) || 0,
             x: e.clientX, y: e.clientY, lastY: e.clientY, pid: e.pointerId, type: e.pointerType, active: false, copy: false,
             tile: tile, grip: grip, name: h ? h.name : '', timer: 0, ghost: null };
    if (e.pointerType !== 'mouse') {
      var d = drag;
      drag.timer = setTimeout(function () {
        if (drag === d && !d.active) { d.copy = true; grip.classList.add('copy-armed'); try { if (navigator.vibrate) navigator.vibrate(30); } catch (x) {} }
      }, LONG_PRESS_MS);
    }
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
    var copyNow = drag.copy || e.ctrlKey || e.metaKey;
    drag.ghost.classList.toggle('copy', !!(copyNow && over && over.getAttribute('data-drop') === 'group'));
  });

  document.addEventListener('pointerup', function (e) {
    if (!drag || e.pointerId !== drag.pid) return;
    var d = drag;
    if (!d.active) { endDrag(); return; }
    var over = dropElAt(e.clientX, e.clientY);
    var copy = d.copy || e.ctrlKey || e.metaKey;
    endDrag();
    if (!over) return;
    var kind = over.getAttribute('data-drop');
    if (kind === 'pool') dropHeadset(d.id, d.from, { kind: 'pool' }, false);
    else dropHeadset(d.id, d.from, { kind: 'group', gid: parseInt(over.getAttribute('data-gid'), 10) }, copy);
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
    groups.forEach(function (g) {
      html += '<label><input type="checkbox" data-mgid="' + g.id + '"' + (g.headsetIds.indexOf(hid) >= 0 ? ' checked' : '') + '><span class="sw" style="background:' + esc(g.color) + '"></span>' + esc(g.name) + '</label>';
    });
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
      var gid = parseInt(cb.getAttribute('data-mgid'), 10);
      var g = groupById(gid);
      if (!g) return;
      var i = g.headsetIds.indexOf(hid);
      if (cb.checked && i < 0) g.headsetIds.push(hid);
      if (!cb.checked && i >= 0) g.headsetIds.splice(i, 1);
      applyMemberOps(hid, [[gid, cb.checked ? 'add' : 'remove']]);
    });
  }

  // ---- page events ----------------------------------------------------------------------------------
  document.addEventListener('click', function (e) {
    var el = e.target;
    if (!el.closest) return;
    var menuBtn = el.closest('[data-menu]');
    if (menuBtn) { e.stopPropagation(); if (openMenu && openMenu.btn === menuBtn) closeMenu(); else showMenu(menuBtn); return; }
    if (openMenu && !el.closest('.menu')) closeMenu();

    var ren = el.closest('[data-rename]');
    if (ren) { editingGroup = parseInt(ren.getAttribute('data-rename'), 10); pendingRender = false; renderAll(true); focusEdit(); return; }
    var del = el.closest('[data-delgroup]');
    if (del) { deleteGroup(parseInt(del.getAttribute('data-delgroup'), 10)); return; }
    var lb = el.closest('[data-listen]');
    if (lb) { toggleListen(parseInt(lb.getAttribute('data-listen'), 10)); return; }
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

  function saveOperator() {
    opName = $('op-name').value.trim();
    lsSet('vrhm-talk-operator', opName);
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
    var hk = String((cfg.settings && cfg.settings.hotkey) || 'Space');
    $('help-text').textContent = t('Help', hk);
    renderMic();
  }

  function stopAll() {
    ensureAudioCtx();
    var cur = talk;
    talk = null;
    setTrackEnabled(false);
    Object.keys(listens).forEach(function (k) { listenStopLocal(parseInt(k, 10)); });
    applyHalfDuplex();
    updateDynamic();
    deliveryClear();
    // The emergency stop goes out at once, and once more through the talk chain: a start still in flight
    // is then followed by a stop-all even when the server handled the two requests out of order.
    chain = chain.then(function () { return api('POST', '/api/voice/stop-all', {}, 15000); }).catch(function () {});
    api('POST', '/api/voice/stop-all', {}, 15000).then(function (r) {
      var d = r.data || {};
      if (r.ok && d.ok) toast(t('StopAllDone'));
      else if (r.ok) toast(t('StopAllPartial'), true);
      else toast(d.error || t('ErrGeneric'), true);
      return pollState().catch(function () {});
    }).catch(function () { toast(t('ErrGeneric'), true); });
    return cur;
  }

  function init() {
    // banners and texts first, with the English defaults
    // The name typed (or drawn) on this device is kept; a device without one draws a funny one.
    opName = (lsGet('vrhm-talk-operator') || '').trim();
    if (!opName) { opName = funName(''); lsSet('vrhm-talk-operator', opName); }
    $('op-name').value = opName;
    $('op-dice').addEventListener('click', function () {
      $('op-name').value = funName($('op-name').value);
      saveOperator();
      validateOperator();
    });
    $('op-name').addEventListener('input', function () { this.setAttribute('data-touched', '1'); validateOperator(); opName = this.value.trim(); lsSet('vrhm-talk-operator', opName); });
    validateOperator();
    applyStaticTexts();
    updateBanners();

    $('btn-mic').addEventListener('click', function () { if (mic.wantLive) micDisable(); else micEnable(); });
    $('btn-stopall').addEventListener('click', stopAll);
    $('mic-device').addEventListener('change', onMicDeviceChange);
    fillMicDevices();
    $('btn-newgroup').addEventListener('click', createGroup);
    $('chk-halfduplex').checked = lsGet(HALF_DUPLEX_KEY) !== '0';
    $('chk-halfduplex').addEventListener('change', function () { lsSet(HALF_DUPLEX_KEY, this.checked ? '1' : '0'); applyHalfDuplex(); });
    $('chk-latch').addEventListener('change', function () {
      if (talk) stopTalk();   // finish the current talk (hold or latched) before the mode changes
      latch = this.checked; lsSet('vrhm-talk-latch', latch ? '1' : '0');
    });

    var q = '/api/voice/config?operator=' + encodeURIComponent(opName);
    api('GET', q, undefined, 8000).then(function (r) {
      if (r.ok && r.data && r.data.ok) {
        cfg = r.data;
        texts = r.data.texts || {};
      }
    }).catch(function () {}).then(function () {
      var saved = lsGet('vrhm-talk-latch');
      latch = saved === null ? !!(cfg.settings && cfg.settings.latchMode) : saved === '1';
      $('chk-latch').checked = latch;
      applyStaticTexts();
      updateBanners();
      return Promise.all([loadHeadsets(), loadGroups()].map(function (p) { return p.catch(function () {}); }));
    }).then(function () {
      renderAll();
      remoteStart();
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
