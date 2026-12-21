/*
 * voice_client.js - the operator side of push to talk, shared by the Talk page (vrhm_talk.js) and the
 * talk button of the capture pages (ptt_button.js). See docs/talk-technical.md.
 *
 * - The microphone is open only while the operator talks (or tests it): opened on press, closed on release,
 *   so the browser microphone indicator is on only then.
 * - The WHIP connection to MediaMTX (path ptt/op-<name>-<page>) stays up between talks and carries silence,
 *   so a press only waits for the microphone. <page> is drawn per page: two pages never share a path, even
 *   with the same operator name.
 * - The voice goes through voice_guard.js (loop protection) before it is sent. When the operator hears their own
 *   voice come back, voice_near.js finds the headset next to them and lowers the voice there only.
 * - start / stop requests are sent in order; a start answered after the release is stopped again.
 * - source 'call' = phone call: it is renewed every minute (a headset ends a talk after 10 minutes by itself) and
 *   ends here when it was ended on the server (STOP ALL of another operator).
 *
 * VoiceClient.create(hooks) -> client. hooks: t(key,...), toast(msg,isErr), cfg() (GET /api/voice/config answer),
 * operator() (name), onTalk(), onConn(), onLevel(level 0..1, silentWarning), onDelivery(), onGuard(state);
 * idleCloseMs closes the connection after that long without a talk (0 = never).
 * Instant press (ADR-0056): vc.ready(ids) keeps the voice path ready on those headsets (POST /api/voice/ready,
 * renewed every 60 s): the connection stays up, the microphone stays open but sends nothing, and each headset plays
 * the path silently, so a press is heard at once. vc.ready([]) releases everything.
 * ASCII only.
 */
(function () {
  'use strict';

  var SIGNAL_TIMEOUT_MS = 6000;
  var MIC_SILENT_RMS = 0.01;          // below this RMS (about -40 dBFS) the microphone counts as silent
  var MIC_SILENT_WARN_MS = 2500;      // talking with a silent microphone this long shows the warning
  var CALL_RENEW_MS = 60000, CALL_GONE_POLLS = 6;
  var READY_RENEW_MS = 60000, READY_DEBOUNCE_MS = 600;
  var DELIVERY_POLL_MS = 500, HEARD_HOLD_MS = 1500;   // a pause between words is not "not heard"

  function lsGet(k) { try { return localStorage.getItem(k); } catch (e) { return null; } }
  function lsSet(k, v) { try { localStorage.setItem(k, v); } catch (e) {} }
  function randomId(n) { var s = ''; while (s.length < n) s += Math.random().toString(36).slice(2); return s.slice(0, n); }

  // JSON request. Resolves {status, ok, data} for every HTTP answer, rejects on a network error.
  function api(method, url, body, timeoutMs) {
    var ac = (typeof AbortController !== 'undefined') ? new AbortController() : null;
    var to = ac ? setTimeout(function () { ac.abort(); }, timeoutMs || 10000) : 0;
    var init = { method: method, headers: {}, cache: 'no-store' };
    var dev = lsGet('vrhm-talk-device');
    if (dev) init.headers['X-VRHM-Device'] = dev;   // who asks: presence and permissions (Test-VoicePermission)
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

  // ---- operator name of this device ------------------------------------------------------------
  // Kept in this browser and registered on the server, which hands out a random name nobody else uses to a
  // device without one. claimName(name) registers a typed name, claimName('', current) draws another one.
  // Resolves {name, inUse}: inUse = another device uses that name.
  var NAME_KEY = 'vrhm-talk-operator', DEVICE_KEY = 'vrhm-talk-device';
  function claimName(name, not) {
    var dev = lsGet(DEVICE_KEY);
    if (!dev) { dev = randomId(12); lsSet(DEVICE_KEY, dev); }
    return api('POST', '/api/voice/operator', { device: dev, name: name || '', not: not || '' }, 8000).then(function (r) {
      var d = r.data || {};
      if (!r.ok || !d.ok || !d.name) throw new Error(d.error || 'name');
      lsSet(NAME_KEY, d.name);
      return { name: d.name, inUse: !!d.inUse };
    });
  }
  function storedName() { return (lsGet(NAME_KEY) || '').trim(); }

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
  function webrtcBase(cfg, kind) {
    var b = kind === 'whip' ? cfg.whipBaseUrl : cfg.whepBaseUrl;
    if (b) return String(b).replace(/\/+$/, '');
    if (cfg.webrtcPort) return location.protocol + '//' + location.hostname + ':' + cfg.webrtcPort;
    return '';
  }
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

  // ---- audio context and loop guard -------------------------------------------------------------
  var audioCtx = null, guardReady = null;
  function ensureAudioCtx() {
    try {
      if (!audioCtx) { var AC = window.AudioContext || window.webkitAudioContext; if (AC) audioCtx = new AC({ latencyHint: 'interactive' }); }
      if (audioCtx && audioCtx.state === 'suspended') { var p = audioCtx.resume(); if (p && p.catch) p.catch(function () {}); }
    } catch (e) {}
    return audioCtx;
  }
  ['pointerdown', 'keydown', 'click'].forEach(function (ev) {
    document.addEventListener(ev, function () { if (audioCtx && audioCtx.state === 'suspended') ensureAudioCtx(); }, true);
  });
  // Everything the page plays from the headsets also goes into this node: the operator microphone takes it out of
  // what it sends (see micOpen). The browser echo canceller does not always see sound played through WebAudio.
  var playedNode = null;
  function played() {
    var ctx = ensureAudioCtx();
    if (!ctx) return null;
    if (!playedNode || playedNode.context !== ctx) playedNode = ctx.createGain();
    return playedNode;
  }
  // Options of the guard that sits on the sound of one headset: lowers it when the headset is next to the PC (near) and
  // levels a quiet headset microphone (agc, up to +20 dB). settings: the /api/voice/config settings.
  function listenGuardOptions(settings) {
    settings = settings || {};
    return { maxLagMs: 1500, cancel: false, near: settings.nearVoiceReduction !== false, agc: settings.listenAgc !== false, agcMax: 10, agcMin: 0.002 };
  }
  // Resolves a loop guard node (voice_guard.js), or null where AudioWorklet is not available (plain HTTP page).
  // options: {maxLagMs, agc}; onState receives its state changes.
  function createGuard(options, onState) {
    var ctx = ensureAudioCtx();
    if (!ctx || !ctx.audioWorklet || typeof AudioWorkletNode === 'undefined') return Promise.resolve(null);
    if (!guardReady) guardReady = ctx.audioWorklet.addModule('/assets/voice_guard.js');
    return guardReady.then(function () {
      var n = new AudioWorkletNode(ctx, 'voice-guard', { numberOfInputs: options.external ? 2 : 1, numberOfOutputs: 1, outputChannelCount: [1], channelCount: 1, channelCountMode: 'explicit', processorOptions: options });
      n.port.onmessage = function (e) { if (onState) onState(e.data); };
      return n;
    }).catch(function () { guardReady = null; return null; });
  }

  // Headsets under an announcement (hushedIds of GET /api/voice/state): their microphone is played silent here until
  // the announcement and its end sound are over. setHush(ids) is fed by whatever page reads the voice state.
  var hush = {}, hushPlayers = [];
  function setHush(ids) {
    var n = {}, changed = false;
    (ids || []).forEach(function (i) { n[String(i)] = true; });
    Object.keys(n).concat(Object.keys(hush)).forEach(function (k) { if (!!n[k] !== !!hush[k]) changed = true; });
    hush = n;
    if (changed) hushPlayers.forEach(function (p) { p(); });
    return changed;
  }
  function hushed(id) { return id != null && !!hush[String(id)]; }

  // Plays a headset microphone (WHEP path micPath) with the voice of the operator taken out of it. Used by the talk
  // button of the capture pages; the Talk page has its own, for many headsets at once.
  // opt: {cfg() (GET /api/voice/config answer), reference() -> Promise of the node the operator voice comes out of,
  // gain (optional, 1 = as received: the headset mic level of the Talk page sliders), headsetId (optional: silent while
  // this headset is under an announcement, see setHush)}.
  // Returns {level() (0..1), playing(), setGain(g), close()}. A path that is not published yet is tried again until close().
  // Example: var a = VoiceClient.playMic('mic/q3_blue', {cfg: cfg, reference: voice.output}); ... a.close();
  function playMic(micPath, opt) {
    var ctx = ensureAudioCtx(), base = webrtcBase(opt.cfg(), 'whep'), open = true, pc = null, loc = '', timer = 0, nodes = [], meter = null, buf = null, audio = null, outGain = null;
    var gainWanted = (opt.gain != null && isFinite(opt.gain)) ? Math.max(0, opt.gain) : 1;
    function applyGain() { if (outGain) outGain.gain.value = hushed(opt.headsetId) ? 0 : gainWanted; }
    hushPlayers.push(applyGain);
    function drop() {
      clearTimeout(timer); deleteSession(loc); loc = '';
      if (pc) { pc.ontrack = pc.onconnectionstatechange = null; try { pc.close(); } catch (e) {} pc = null; }
      nodes.forEach(function (n) { try { n.disconnect(); if (n.port) n.port.postMessage('stop'); } catch (e) {} });
      nodes = []; meter = null;
      if (audio) { try { audio.pause(); } catch (e) {} audio.srcObject = null; audio = null; }
    }
    function again(ms) { drop(); if (open) timer = setTimeout(connect, ms); }
    function connect() {
      if (!open || !base || !ctx) return;
      var my = pc = new RTCPeerConnection();
      my.addTransceiver('audio', { direction: 'recvonly' });
      my.ontrack = function (evt) {
        try { if ('jitterBufferTarget' in evt.receiver) evt.receiver.jitterBufferTarget = 0; if ('playoutDelayHint' in evt.receiver) evt.receiver.playoutDelayHint = 0; } catch (e) {}
        var stream = evt.streams[0] || new MediaStream([evt.track]);
        audio = new Audio(); audio.muted = true; audio.srcObject = stream;      // Chrome only feeds WebAudio from a stream that plays
        var p = audio.play(); if (p && p.catch) p.catch(function () {});
        Promise.all([createGuard({ maxLagMs: 3000, external: true }), createGuard(listenGuardOptions(((opt.cfg && opt.cfg()) || {}).settings)), opt.reference()]).then(function (g) {
          if (my !== pc) { g.slice(0, 2).forEach(function (n) { if (n) n.port.postMessage('stop'); }); return; }
          var src = ctx.createMediaStreamSource(stream), last = src, tap = ctx.createGain();
          meter = ctx.createAnalyser(); meter.fftSize = 1024; buf = new Float32Array(1024);
          nodes = [src, tap, meter];
          if (g[0]) { g[2].connect(tap); tap.connect(g[0], 0, 1); last.connect(g[0]); last = g[0]; nodes.push(g[0]); }
          last.connect(meter);
          if (g[1]) { last.connect(g[1]); last = g[1]; nodes.push(g[1]); }
          outGain = ctx.createGain(); applyGain(); nodes.push(outGain);
          last.connect(outGain); last = outGain;
          last.connect(ctx.destination);
          if (played()) last.connect(played());
          nodes.refOff = function () { try { g[2].disconnect(tap); } catch (e) {} };
        }).catch(function () {});
      };
      my.onconnectionstatechange = function () { if (my === pc && /failed|closed|disconnected/.test(my.connectionState)) { end(); again(500); } };
      signal(base + '/' + encodeURI(micPath) + '/whep', my).then(function (r) {
        if (my !== pc) { deleteSession(r.location); return null; }
        loc = r.location;
        return my.setRemoteDescription({ type: 'answer', sdp: r.sdp });
      }).catch(function () { if (my === pc) { end(); again(400); } });
    }
    function end() { if (nodes.refOff) nodes.refOff(); }
    connect();
    return {
      level: function () {
        if (!meter) return 0;
        meter.getFloatTimeDomainData(buf);
        for (var i = 0, s = 0; i < buf.length; i++) s += buf[i] * buf[i];
        return Math.max(0, Math.min(1, (10 * Math.log10(s / buf.length + 1e-10) + 60) / 60));
      },
      playing: function () { return !!meter; },
      setGain: function (g) { gainWanted = Math.max(0, Number(g) || 0); applyGain(); },
      close: function () { open = false; end(); drop(); var i = hushPlayers.indexOf(applyGain); if (i >= 0) hushPlayers.splice(i, 1); }
    };
  }

  function micAvailable() { return !!(navigator.mediaDevices && navigator.mediaDevices.getUserMedia); }

  // Operator text and colour class of a delivery status. Example: heardInfo('heard', t) -> {cls:'ok', txt:'Hears you'}
  function heardInfo(status, t) {
    switch (status) {
      case 'heard': return { cls: 'ok', txt: t('HeardYes') };
      case 'silent': return { cls: 'warn', txt: t('HeardSilent') };
      case 'waiting': return { cls: 'warn', txt: t('HeardWaiting') };
      case 'novoice': return { cls: 'bad', txt: t('HeardNoVoice') };
      default: return { cls: 'bad', txt: t('HeardNo') };
    }
  }
  function targetKey(tg) { return tg.announce ? 'announce' : tg.type === 'all' ? 'all' : tg.type + ':' + tg.id; }

  function create(hooks) {
    var t = hooks.t;
    function call(name) { if (hooks[name]) hooks[name].apply(null, Array.prototype.slice.call(arguments, 1)); }

    var vc = {
      talk: null,                                  // {key, target, source, pressedAt, sent} while talking
      voiceId: randomId(6),
      readyIds: [],                                // headsets the voice path is kept ready on (vc.ready)
      readyOn: [],                                 // the ones the server confirmed
      conn: { status: 'off', pc: null, path: '', location: '', seq: 0, retryN: 0, retryTimer: 0, discTimer: 0, want: false, error: '' },
      mic: { stream: null, opening: false, testing: false, error: '', granted: false, openMs: 0 },
      delivery: { timer: 0, busy: false, byId: {}, heardAt: {}, summary: null },
      guard: null                                  // last state of the loop guard
    };
    var conn = vc.conn, mic = vc.mic, delivery = vc.delivery;
    var chain = Promise.resolve(), stopPending = null, idleTimer = 0;
    var out = null;                                // {dest, guard}: silent until a microphone is connected to it
    var meter = { analyser: null, buf: null, src: null, timer: 0, silentSince: 0 };

    // ---- headset next to the operator -----------------------------------------------------------
    var near = null, nearIds = [], nearLoading = null;
    function loadNear() {
      if (window.VRHMNear) return Promise.resolve();
      if (!nearLoading) nearLoading = new Promise(function (resolve, reject) {
        var s = document.createElement('script');
        s.src = '/assets/voice_near.js'; s.onload = resolve; s.onerror = function () { nearLoading = null; reject(new Error('voice_near.js')); };
        document.head.appendChild(s);
      });
      return nearLoading;
    }
    function nearReady(ids) {
      nearIds.length = 0;
      Array.prototype.push.apply(nearIds, ids);
      if (near || (hooks.cfg().settings || {}).nearVoiceReduction === false) return;
      loadNear().then(function () {
        if (near) return;
        near = window.VRHMNear.create({ ids: nearIds, send: function (list, level, hold) {
          api('POST', '/api/voice/reduce', { operator: hooks.operator(), voiceId: vc.voiceId, headsetIds: list, db: level, holdMs: hold }, 3000).catch(function () {});
        } });
      }).catch(function () {});
    }

    vc.path = function () { return operatorPath(hooks.operator()) + '-' + vc.voiceId; };
    // Adds work after the talk requests already sent (STOP ALL goes last).
    vc.queue = function (fn) { chain = chain.then(fn).catch(function () {}); return chain; };

    if (navigator.permissions && navigator.permissions.query) {
      try {
        navigator.permissions.query({ name: 'microphone' }).then(function (p) {
          mic.granted = p.state === 'granted';
          p.onchange = function () { mic.granted = p.state === 'granted'; };
        }).catch(function () {});
      } catch (e) {}
    }

    // ---- connection (WHIP), kept open between talks ---------------------------------------------
    function setConn(status, error) { conn.status = status; if (error !== undefined) conn.error = error; call('onConn'); }

    function openOutput() {
      if (out) return Promise.resolve(out);
      var ctx = ensureAudioCtx();
      if (!ctx || !ctx.createMediaStreamDestination) return Promise.reject(new Error('no audio'));
      return createGuard({ maxLagMs: 3000, agc: true }, function (s) {
        vc.guard = s;
        if (vc.talk && near) near.offer(s, Date.now());
        if (vc.talk && s.loopDb != null && s.active) vc.talk.loopDb = Math.max(s.loopDb, vc.talk.loopDb == null ? -99 : vc.talk.loopDb);
        call('onGuard', s);
      }).then(function (g) {
        if (out) return out;
        var dest = ctx.createMediaStreamDestination();
        dest.channelCount = 1;
        var input = g || ctx.createGain();
        input.connect(dest);
        out = { dest: dest, input: input };
        return out;
      });
    }

    // Resolves the node the outgoing voice comes out of: the reference of the echo cancellers of Listen.
    vc.output = function () { return openOutput().then(function (o) { return o.input; }); };

    function closePc() {
      conn.seq++;
      clearTimeout(conn.discTimer);
      deleteSession(conn.location); conn.location = '';
      if (conn.pc) { var pc = conn.pc; conn.pc = null; pc.onconnectionstatechange = null; try { pc.close(); } catch (e) {} }
    }
    function retry(reason) {
      if (!conn.want) return;
      closePc();
      clearTimeout(conn.retryTimer);
      conn.retryN++;
      setConn('retry', reason || conn.error);
      conn.retryTimer = setTimeout(connectNow, Math.min(15000, 1000 * Math.pow(2, Math.min(conn.retryN - 1, 4))));
    }
    function connectNow() {
      if (!conn.want) return;
      closePc();
      var base = webrtcBase(hooks.cfg(), 'whip');
      if (!base) { setConn('error', 'WebRTC port unknown'); return; }
      var my = ++conn.seq;
      conn.path = vc.path();
      if (conn.status !== 'retry') setConn('connecting');
      openOutput().then(function (o) {
        if (my !== conn.seq) return null;
        var pc = new RTCPeerConnection();
        conn.pc = pc;
        pc.addTransceiver(o.dest.stream.getAudioTracks()[0], { direction: 'sendonly', streams: [o.dest.stream] });
        pc.onconnectionstatechange = function () {
          if (my !== conn.seq) return;
          var s = pc.connectionState;
          if (s === 'connected') { clearTimeout(conn.discTimer); conn.retryN = 0; setConn('live', ''); }
          else if (s === 'failed' || s === 'closed') retry('connection ' + s);
          else if (s === 'disconnected') {
            clearTimeout(conn.discTimer);
            conn.discTimer = setTimeout(function () { if (my === conn.seq && pc.connectionState === 'disconnected') retry('connection lost'); }, 3000);
          }
        };
        return signal(base + '/' + conn.path + '/whip', pc).then(function (r) {
          if (my !== conn.seq) { deleteSession(r.location); return null; }
          conn.location = r.location;
          return pc.setRemoteDescription({ type: 'answer', sdp: r.sdp });
        });
      }).catch(function (err) { if (my === conn.seq) retry(String(err && err.message || err)); });
    }
    function idleLater() {
      clearTimeout(idleTimer);
      if (hooks.idleCloseMs && !vc.readyIds.length) idleTimer = setTimeout(function () { if (!vc.talk && !vc.readyIds.length) vc.disconnect(); }, hooks.idleCloseMs);
    }

    // ---- instant press: links kept ready -------------------------------------------------------------
    var ready = { timer: 0, debounce: 0, sentKey: '', busy: false, again: false };
    function readySend() {
      clearTimeout(ready.debounce); ready.debounce = 0;
      if (ready.busy) { ready.again = true; return; }
      var ids = vc.readyIds.slice(), on = ids.length > 0;
      if (!on && !ready.sentKey) return;
      if (!hooks.operator()) return;
      ready.busy = true;
      ready.sentKey = on ? ids.join(',') : '';
      api('POST', '/api/voice/ready', { operator: hooks.operator(), voiceId: vc.voiceId, headsetIds: ids, on: on }, 15000).then(function (r) {
        vc.readyOn = (r.ok && r.data && r.data.ok && on) ? (r.data.ready || []) : [];
        // The microphone stays open between talks only where a headset really keeps the path ready.
        if (vc.readyOn.length) { if (mic.granted) micOpen().catch(function () {}); }
        else if (!vc.talk && !mic.testing) micClose();
        call('onConn');
      }).catch(function () {}).then(function () {
        ready.busy = false;
        if (ready.again) { ready.again = false; readySend(); }
      });
    }
    // Keeps the voice path ready on these headsets (an empty list releases them). Called again on every change of
    // the visible headsets; the same list is only renewed every 60 s.
    vc.ready = function (ids) {
      ids = (ids || []).map(Number).filter(function (n) { return n > 0; }).sort(function (a, b) { return a - b; });
      if (!micAvailable() || !hooks.operator()) ids = [];
      var key = ids.join(',');
      if (key === vc.readyIds.join(',') && (!ids.length || ready.timer)) return;   // no change
      vc.readyIds = ids;
      clearInterval(ready.timer); ready.timer = 0;
      if (ids.length) {
        clearTimeout(idleTimer);
        vc.connect();
        ready.timer = setInterval(readySend, READY_RENEW_MS);
      } else {
        vc.readyOn = [];
        if (!vc.talk && !mic.testing) micClose();
        idleLater();
      }
      if (key !== ready.sentKey) { clearTimeout(ready.debounce); ready.debounce = setTimeout(readySend, READY_DEBOUNCE_MS); }
    };
    // Opens the connection when it is not up. On a page never clicked the browser may keep the audio
    // suspended: the connection then waits for the first click (or for the first talk).
    vc.connect = function () {
      if (!micAvailable() || !hooks.operator()) return;
      if (conn.want && conn.path === vc.path()) return;
      conn.want = true; conn.retryN = 0;
      clearTimeout(conn.retryTimer);
      connectNow();
    };
    vc.prepare = function () {
      if (!micAvailable()) return;
      var ctx = ensureAudioCtx();
      if (!ctx) return;
      openOutput().catch(function () {});          // loads the loop guard ahead of the first press
      if (ctx.state === 'running') { vc.connect(); return; }
      var once = function () { if (ctx.state === 'running') { ctx.removeEventListener('statechange', once); vc.connect(); } };
      ctx.addEventListener('statechange', once);
    };
    vc.disconnect = function () {
      conn.want = false; conn.path = '';
      clearTimeout(conn.retryTimer);
      closePc();
      setConn('off', '');
    };
    // The operator name changed: the voice path follows it.
    vc.renamed = function () { if (conn.want && !vc.talk && conn.path !== vc.path()) vc.connect(); };

    // ---- microphone: open only while talking or testing --------------------------------------------
    function micConstraints() {
      // No automatic gain: it turns the microphone up in every pause, which is what feeds a loop. The guard
      // levels the voice itself and stops doing so when it sees a loop.
      // Echo remover switch of the Talk settings sheet (this browser, on by default).
      var c = { echoCancellation: lsGet('vrhm-talk-echo') !== '0', noiseSuppression: true, autoGainControl: false };
      var dev = lsGet('vrhm-talk-micdevice') || '';
      if (dev) c.deviceId = { exact: dev };
      return c;
    }
    function stopStream(s) { if (s) s.getTracks().forEach(function (tr) { try { tr.onended = null; tr.stop(); } catch (e) {} }); }
    function micWanted() { return !!(vc.talk || mic.testing || vc.readyOn.length); }

    function micClose() {
      clearInterval(meter.timer); meter.timer = 0;
      if (meter.src) { try { meter.src.disconnect(); } catch (e) {} }
      if (mic.ec) { try { if (playedNode) playedNode.disconnect(mic.ec); mic.ec.disconnect(); mic.ec.port.postMessage('stop'); } catch (e) {} mic.ec = null; }
      meter.src = null; meter.analyser = null; meter.silentSince = 0; meter.heard = false;
      stopStream(mic.stream);
      mic.stream = null;
      call('onLevel', 0, false);
    }
    function micRoute() {                          // voice to the connection only while talking
      if (!meter.src || !out) return;
      [meter.src, mic.ec].forEach(function (n) { if (n) { try { n.disconnect(out.input); } catch (e) {} } });
      if (vc.talk) (mic.ec || meter.src).connect(out.input);
    }
    // During a phone call the PC plays the player while the microphone is open: what the PC plays is taken out of
    // what the microphone sends (echo canceller with that sound as reference, delays from 5 ms), or the player hears
    // their own voice a moment later.
    function micEcho(stream) {
      createGuard({ maxLagMs: 1000, minLagMs: 5, external: true }).then(function (g) {
        if (!g) return;
        var ref = played();
        if (mic.stream !== stream || !meter.src || !ref) { g.port.postMessage('stop'); return; }
        meter.src.connect(g); ref.connect(g, 0, 1);
        mic.ec = g;
        micRoute();
      }).catch(function () {});
    }
    function micErrorText(err) {
      var n = err && err.name;
      return (n === 'NotAllowedError' || n === 'SecurityError') ? t('MicDenied') : (n === 'NotFoundError' || n === 'OverconstrainedError' ? t('MicNotFound') : t('MicFailed', (err && err.message) || n));
    }
    // Resolves true when the microphone is open and still wanted, false when it was released meanwhile.
    function micOpen() {
      if (mic.stream) { micRoute(); return Promise.resolve(true); }
      if (mic.opening) return mic.opening;
      var t0 = Date.now();
      var p = openOutput().then(function () {
        var c = micConstraints();
        return navigator.mediaDevices.getUserMedia({ audio: c, video: false }).catch(function (err) {
          if (!c.deviceId || (err.name !== 'OverconstrainedError' && err.name !== 'NotFoundError')) throw err;
          delete c.deviceId;                       // the chosen device is unplugged: use the default one
          return navigator.mediaDevices.getUserMedia({ audio: c, video: false });
        });
      }).then(function (stream) {
        mic.opening = false; mic.granted = true; mic.error = '';
        if (!micWanted()) { stopStream(stream); return false; }
        mic.stream = stream; mic.openMs = Date.now() - t0;
        stream.getAudioTracks()[0].onended = function () { call('toast', t('MicEnded'), true); mic.testing = false; vc.stop(); micClose(); };
        var ctx = ensureAudioCtx();                // an open microphone also lets a suspended context run
        meter.src = ctx.createMediaStreamSource(stream);
        meter.analyser = ctx.createAnalyser();
        meter.analyser.fftSize = 1024;
        meter.buf = new Float32Array(meter.analyser.fftSize);
        meter.src.connect(meter.analyser);
        meter.timer = setInterval(meterTick, 50);
        micRoute();
        micEcho(stream);
        call('onConn');
        return true;
      }).catch(function (err) { mic.opening = false; mic.error = micErrorText(err); throw err; });
      mic.opening = p;
      return p;
    }
    function meterTick() {
      if (!meter.analyser) return;
      meter.analyser.getFloatTimeDomainData(meter.buf);      // bytes would show silence as -42 dB
      var sum = 0;
      for (var i = 0; i < meter.buf.length; i++) sum += meter.buf[i] * meter.buf[i];
      var rms = Math.sqrt(sum / meter.buf.length), now = Date.now();
      var level = Math.max(0, Math.min(1, ((rms > 0 ? 20 * Math.log10(rms) : -100) + 60) / 60));   // -60 dBFS = empty, 0 = full
      if (rms < MIC_SILENT_RMS) { if (!meter.silentSince) meter.silentSince = now; } else { meter.silentSince = 0; meter.heard = true; }
      // A phone call is mostly listening: the warning is only for a microphone that never gave any sound since it opened.
      call('onLevel', level, !meter.heard && !!(meter.silentSince && now - meter.silentSince >= MIC_SILENT_WARN_MS));
    }

    // Hold-to-test: shows the level without talking.
    vc.testMic = function (on) {
      if (!on) { mic.testing = false; if (!vc.talk && !vc.readyOn.length) micClose(); return; }
      if (!micAvailable()) { call('toast', t('NoMicTitle'), true); return; }
      ensureAudioCtx();
      mic.testing = true;
      micOpen().catch(function () { mic.testing = false; call('toast', mic.error, true); });
    };

    // ---- talk ----------------------------------------------------------------------------------------
    function body(target, extra) {
      var b = { operator: hooks.operator(), voiceId: vc.voiceId, target: target };
      Object.keys(extra || {}).forEach(function (k) { b[k] = extra[k]; });
      return b;
    }
    function sendStop(target, extra) {
      var b = body(target, extra);
      stopPending = target;
      chain = chain.then(function () { return api('POST', '/api/voice/ptt/stop', b, 8000); }).catch(function () {})
        .then(function () { if (stopPending === target) stopPending = null; });
    }
    // A second stop 2 s later, only when the operator is not talking again by then.
    function delayedStop(target) { setTimeout(function () { if (!vc.talk) sendStop(target); }, 2000); }

    function endLocal() {
      vc.talk = null;
      if (mic.testing || vc.readyOn.length) micRoute(); else micClose();
      call('onTalk');
      deliveryClear();
      idleLater();
    }
    // A start that failed: stop locally and tell the server (it may still hold the previous target).
    function abort(mine, message) {
      if (vc.talk !== mine) return;
      endLocal();
      if (message) call('toast', message, true);
      if (mine.sent) { sendStop(mine.target); delayedStop(mine.target); }
      call('onAbort');
    }

    function sendStart(mine) {
      mine.sent = true;
      var b = body(mine.target);
      deliveryStart();
      chain = chain.then(function () { return api('POST', '/api/voice/ptt/start', b, 8000); }).then(function (r) {
        if (vc.talk !== mine) {
          // released, stopped by STOP ALL or switched meanwhile. A switch is followed by its own start; in the other
          // cases make sure the headsets this late start reached are stopped again.
          if (!vc.talk) sendStop(mine.target);
          return;
        }
        var d = r.data || {};
        if (r.status === 409) { abort(mine, d.error || t('Disabled')); return; }
        if (!r.ok || !d.ok) { abort(mine, t('TalkFailed', d.error || t('ErrGeneric'))); return; }
        nearReady((d.results || []).filter(function (x) { return x.ok; }).map(function (x) { return x.headsetId; }));
        // A headset the page knows is disconnected is expected to miss the talk: only a connected one is an error.
        var failed = (d.results || []).filter(function (x) { return !x.ok && !(hooks.isOffline && hooks.isOffline(x.headsetId)); });
        if (failed.length) call('toast', t('TalkPartial', failed.map(function (x) { return x.name || x.headsetId; }).join(', ')), true);
      }).catch(function () {
        // timeout or network error: the server may still be starting headsets, stop them (now and once more later)
        if (vc.talk === mine) abort(mine, t('TalkFailed', t('ErrGeneric')));
        else if (!vc.talk) { sendStop(mine.target); delayedStop(mine.target); }
      });
    }

    // The call goes on: the server tells the headsets again, without the chime. Never starts a talk that was stopped.
    function renewCall(mine) {
      mine.renewedAt = Date.now();
      var b = body(mine.target, { renew: true });
      chain = chain.then(function () { return vc.talk === mine ? api('POST', '/api/voice/ptt/start', b, 8000) : null; })
        .then(function (r) { if (r && r.data && r.data.gone) callGone(mine); }).catch(function () {});
    }
    function callGone(mine) { if (vc.talk === mine) { endLocal(); call('toast', t('CallEnded'), true); } }

    // Starts talking: opens the microphone and tells the server at the same time. The first time, the browser
    // asks for the microphone first; the headsets are only called once it is allowed and the talk still wanted.
    vc.start = function (target, source) {
      if (!micAvailable()) { call('toast', t('NoMicTitle'), true); return false; }
      if (!hooks.operator()) { call('toast', t('NeedName'), true); return false; }
      var key = targetKey(target);
      if (vc.talk && vc.talk.key === key) return true;
      ensureAudioCtx();
      var mine = { key: key, target: { type: target.type, id: target.id || 0, announce: !!target.announce }, source: source, pressedAt: Date.now(), sent: false };
      var switching = !!vc.talk;
      vc.talk = mine;
      clearTimeout(idleTimer);
      vc.connect();
      var early = mic.granted || switching;
      if (early) sendStart(mine);
      micOpen().then(function (open) {
        if (vc.talk !== mine) return;
        if (!open) { micOpen(); return; }          // closed by the previous talk while it was opening
        mine.micMs = Date.now() - mine.pressedAt;
        if (!mine.sent) sendStart(mine);
      }).catch(function () { abort(mine, mic.error); });
      call('onTalk');
      return true;
    };
    vc.stop = function () {
      if (!vc.talk) return;
      var cur = vc.talk;
      endLocal();
      if (cur.sent) sendStop(cur.target, { micMs: cur.micMs, loopDb: cur.loopDb });
    };
    // Ends the talk here without telling the server (STOP ALL does).
    vc.stopLocal = function () { if (vc.talk) endLocal(); };
    // The page closes: last chance to stop the headsets.
    vc.close = function () {
      var tg = vc.talk ? vc.talk.target : stopPending;
      if (tg && navigator.sendBeacon) {
        try { navigator.sendBeacon('/api/voice/ptt/stop', new Blob([JSON.stringify(body(tg))], { type: 'application/json' })); } catch (e) {}
      }
      if (ready.sentKey && navigator.sendBeacon) {
        try { navigator.sendBeacon('/api/voice/ready', new Blob([JSON.stringify({ operator: hooks.operator(), voiceId: vc.voiceId, headsetIds: [], on: false })], { type: 'application/json' })); } catch (e) {}
      }
      vc.talk = null; mic.testing = false; vc.readyIds = [];
      micClose();
      deleteSession(conn.location);
    };
    // The voice is really going out: microphone open and connection up.
    vc.onAir = function () { return !!(vc.talk && mic.stream && conn.status === 'live'); };

    // ---- delivery feedback: which target headsets really hear the operator -----------------------
    function deliveryTick() {
      delivery.timer = 0;
      if (!vc.talk) { deliveryClear(); return; }
      var cur = vc.talk, isCall = cur.source === 'call';
      if (isCall && cur.seen && Date.now() - (cur.renewedAt || cur.pressedAt) > CALL_RENEW_MS) renewCall(cur);
      if (!delivery.busy) {
        delivery.busy = true;
        api('GET', '/api/voice/delivery?operator=' + encodeURIComponent(hooks.operator()) + '&voiceId=' + vc.voiceId, undefined, 3000).then(function (r) {
          delivery.busy = false;
          if (!vc.talk) { deliveryClear(); return; }
          var d = r.data || {};
          if (!r.ok || !d.ok) return;
          if (!d.active) { if (isCall && cur.seen && ++cur.gone >= CALL_GONE_POLLS) callGone(cur); return; }
          cur.seen = true; cur.gone = 0;
          var by = {}, now = Date.now();
          (d.headsets || []).forEach(function (h) {
            if (h.status === 'heard') delivery.heardAt[h.headsetId] = now;
            else if (h.status === 'silent' && now - (delivery.heardAt[h.headsetId] || 0) < HEARD_HOLD_MS) {
              h.status = 'heard';
              if (d.summary) { d.summary.heard++; d.summary.silent--; }
            }
            by[h.headsetId] = h;
          });
          delivery.byId = by; delivery.summary = d.summary || null;
          call('onDelivery');
        }).catch(function () { delivery.busy = false; });
      }
      delivery.timer = setTimeout(deliveryTick, DELIVERY_POLL_MS);
    }
    function deliveryStart() { if (!delivery.timer) delivery.timer = setTimeout(deliveryTick, 300); }
    function deliveryClear() {
      if (delivery.timer) { clearTimeout(delivery.timer); delivery.timer = 0; }
      delivery.byId = {}; delivery.heardAt = {}; delivery.summary = null;
      call('onDelivery');
    }
    return vc;
  }

  window.VoiceClient = {
    create: create, api: api, operatorPath: operatorPath, claimName: claimName, storedName: storedName, targetKey: targetKey,
    micAvailable: micAvailable, ensureAudioCtx: ensureAudioCtx, createGuard: createGuard, played: played, listenGuardOptions: listenGuardOptions, playMic: playMic, setHush: setHush, hushed: hushed, heardInfo: heardInfo,
    signal: signal, deleteSession: deleteSession, webrtcBase: webrtcBase, lsGet: lsGet, lsSet: lsSet
  };
}());
