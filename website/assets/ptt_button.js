/*
 * ptt_button.js - push to talk button of the capture pages (video_monitor.html tiles and <name>[video].html).
 * ASCII only. Needs nothing until a button is ready: voice_client.js, the configuration and the texts are then
 * loaded once, and one voice client is shared by every button of the page.
 *
 *   PttButton.update(button, headsetId, ready)    // on every status poll
 *   PttButton.bindToggle(toggleButton, modeEl)    // button that shows or hides the talk buttons of the page,
 *                                                 // and the walkie-talkie / phone call switch (call_mode.js)
 *
 * Voice is off on a capture page until the operator turns it on with the toggle (kept in this browser). Then the voice
 * path is kept ready on the headsets of the page (VoiceClient.ready, ADR-0056), so a press is heard at once.
 * Phone call: Join call hears that headset and opens the microphone until Leave call (Mute next to it); one headset at a
 * time per page. Walkie-talkie: one Hold to talk button: the operator and the player hear each other only while held.
 *
 * ready = the ptt_ready field of /api/headsets-status and /api/headset-status. The button is hidden while it is
 * false (a running talk keeps it until it ends).
 * Colours: amber = opening, red = on air, then the dot turns green
 * when the headset really plays the voice and stays red when it does not.
 * Without a microphone API (plain HTTP page on another device) the button opens the Talk page, which leads to HTTPS.
 */
(function () {
  'use strict';
  var CM = window.CallMode, ICON = CM.ICON.walkie;
  var CSS = '.ptt-btn{display:inline-flex;align-items:center;gap:6px;min-width:44px;min-height:36px;padding:4px 14px;border-radius:999px;' +
    'border:1px solid rgba(255,255,255,0.35);background:rgba(0,0,0,0.65);color:#fff;font:700 14px system-ui,-apple-system,"Segoe UI",sans-serif;' +
    'cursor:pointer;user-select:none;-webkit-user-select:none;-webkit-touch-callout:none;touch-action:none;white-space:nowrap}' +
    '.ptt-btn[hidden]{display:none!important}.ptt-btn svg{width:18px;height:18px;flex:none}' +
    '.ptt-btn .ptt-ico{display:flex}.ptt-btn.call{background:#15803d;border-color:#86efac}.ptt-btn:hover{border-color:#3b82f6}.ptt-btn:focus-visible{outline:3px solid #3b82f6;outline-offset:2px}' +
    '.ptt-btn .ptt-dot{display:none;width:10px;height:10px;border-radius:50%;background:#fff;flex:none}' +
    '.ptt-btn.wait{background:#b45309;border-color:#f59e0b}.ptt-btn.air{background:#dc2626;border-color:#fca5a5}' +
    '.ptt-btn.join{background:#15803d;border-color:#86efac}.ptt-btn.leave{background:#7f1d1d;border-color:#fca5a5}.ptt-btn.mute.on{background:#450a0a;border-color:#ef4444;color:#fca5a5}' +
    '.ptt-btn.hold{background:#15803d;border-color:#86efac}.ptt-btn.hold.air{background:#dc2626}.ptt-btn2{margin-left:6px}' +
    '.ptt-btn.hear{background:#15803d;border-color:#86efac}.ptt-btn .ptt-ear{display:none;width:34px;height:6px;border-radius:3px;background:rgba(0,0,0,0.45);overflow:hidden;flex:none}' +
    '.ptt-btn.answer .ptt-ear{display:block}.ptt-btn .ptt-ear i{display:block;height:100%;width:0;background:#4ade80}.ptt-btn.hear .ptt-ear i{background:#fff}' +
    '.ptt-btn.air .ptt-dot{display:block;background:#fbbf24}.ptt-btn.air .ptt-dot.ok{background:#22c55e;box-shadow:0 0 0 2px #fff}.ptt-btn.air .ptt-dot.bad{background:#111;box-shadow:0 0 0 2px #fff}' +
    '#ptt-btn-toast{position:fixed;left:50%;bottom:70px;transform:translateX(-50%);z-index:10001;max-width:90vw;padding:10px 18px;border-radius:8px;background:#222;border:1px solid #ef4444;color:#eee;font:14px system-ui,sans-serif}';
  var EN = {
    PttToggleHide: 'Hide the talk buttons', PttToggleShow: 'Show the talk buttons',
    OnAir: 'ON AIR', JoinCall: 'Join call', InCallWith: 'In call: {0}', InCallWithTip: 'This headset is in your call with {0}. Press to leave that call.', LeaveCall: 'Leave call', JoinCallTip: 'Talk to this headset only and hear it at once.', PttCalling: 'Calling...',
    Mute: 'Mute', Muted: 'Muted', MuteTip: 'Muted: you only listen. Tap again to talk.', HoldToTalk: 'Hold to talk', HoldTalking: 'Talking...',
    HoldToTalkTip: 'Your microphone is open while held. You keep hearing the players.', CallEnded: 'The call was ended.', PttNoAnswer: 'You cannot hear this player: {0}',
    LoopWarn: 'Audio loop: move the microphone away from the headset.'
  };
  var VC = null, voice = null, loading = null, cfg = {}, texts = {}, opName = '';
  var buttons = [], toastTimer = 0;

  function t(key) {
    var s = texts[key] || EN[key] || key;
    for (var i = 1; i < arguments.length; i++) s = s.split('{' + (i - 1) + '}').join(String(arguments[i]));
    return s;
  }
  function toast(msg) {
    var el = document.getElementById('ptt-btn-toast');
    if (!el) { el = document.createElement('div'); el.id = 'ptt-btn-toast'; el.setAttribute('role', 'alert'); document.body.appendChild(el); }
    el.textContent = msg; el.hidden = false; el.style.display = '';
    clearTimeout(toastTimer);
    toastTimer = setTimeout(function () { el.style.display = 'none'; }, 5000);
  }
  function micAvailable() { return !!(navigator.mediaDevices && navigator.mediaDevices.getUserMedia); }
  function phone() { return CM.get() === 'phone'; }

  // Loads the voice client, the configuration and the operator name, once.
  function load() {
    if (loading) return loading;
    loading = new Promise(function (resolve, reject) {
      if (window.VoiceClient) { resolve(); return; }
      var s = document.createElement('script');
      s.src = '/assets/voice_client.js'; s.onload = resolve; s.onerror = reject;
      document.head.appendChild(s);
    }).then(function () {
      VC = window.VoiceClient;
      opName = VC.storedName();
      return Promise.all([VC.api('GET', '/api/voice/config'), VC.claimName(opName, '')]);
    }).then(function (r) {
      cfg = r[0].data || {}; texts = cfg.texts || {}; CM.configure(cfg.settings); opName = r[1].name;
      voice = VC.create({
        t: t, toast: toast, cfg: function () { return cfg; }, operator: function () { return opName; },
        onTalk: function () { talkChanged(); renderAll(); }, onConn: renderAll, onDelivery: function () { callGuard(); renderAll(); },
        onGuard: function (s) { if (s.active && voice.talk && !voice.talk.warned) { voice.talk.warned = true; toast(t('LoopWarn')); } },
        idleCloseMs: 300000
      });
      setInterval(function () { if (!voice.talk) VC.claimName(opName, '').then(function (n) { opName = n.name; }).catch(function () {}); }, 300000);
      renderAll();
    });
    loading.catch(function () { setTimeout(function () { loading = null; }, 5000); });
    return loading;
  }

  // ---- the way back: microphone of the headset talked to ----------------------------------------
  // answer = {id, play, owned (this page started the Listen on the server), call, until, since, timer}
  var CALL_SILENT_MS = 10000, CALL_RETRY_MS = 10000, answerFailed = false;
  var answer = null;
  // joined = {id, muted, at}: the headset this page is in a call with. Its microphone plays here until Leave call.
  var joined = null, lastTalk = null;
  function answerSync() {
    if (joined && (!answer || answer.id !== joined.id)) { answerClose(); answerOpen(joined.id); answer.call = true; }
    else if (!joined && answer) answerClose();
  }
  // The microphone of the joined headset, after a join, a mute change or a call mode change.
  function joinTalk() {
    if (!voice) return;
    var want = !!(joined && phone() && !joined.muted), cur = voice.talk;
    if (want && !(cur && cur.key === 'headset:' + joined.id)) voice.start({ type: 'headset', id: joined.id }, 'call');
    else if (!want && cur && cur.source === 'call') voice.stop();
  }
  // A call ended without this page (Stop all, the server dropped it): stay in, muted.
  function talkChanged() {
    var cur = voice.talk;
    if (lastTalk && !cur && lastTalk.source === 'call' && joined && phone() && !joined.muted) joined.muted = true;
    lastTalk = cur;
    answerSync();
  }
  function join(b) {
    if (other()) { link.send({ action: 'join', target: { type: 'headset', id: b.id } }); return; }   // one live call: the page that has it switches
    if (!micAvailable()) { window.open('/vrhm_talk.html', '_blank'); return; }
    b.pending = true; render(b);
    load().then(function () {
      b.pending = false;
      joinNow(b.id);
    }).catch(function () { b.pending = false; render(b); toast('Server unreachable'); });
  }
  function joinNow(id) {
    if (voice.talk) voice.stop();
    joined = { id: id, muted: true, at: Date.now() };   // a call starts muted: the operator hears the player, unmutes to talk
    answerFailed = false;
    answerSync(); joinTalk(); renderAll();
  }

  // ---- the call of another page of this browser (CallMode.link): shown here, its buttons act on that page ----
  var link = CM.link({
    operator: function () { if (opName) return opName; try { return (localStorage.getItem('vrhm-talk-operator') || '').trim(); } catch (e) { return ''; } },
    get: function () { return { joined: joined ? { type: 'headset', id: joined.id, muted: !!joined.muted, at: joined.at, hold: !!joined.hold, ids: [joined.id] } : null, talking: voice && voice.talk ? voice.talk.key : '', talkIds: voice && voice.talk && voice.talk.target.type === 'headset' ? [voice.talk.target.id] : [] }; },
    onCommand: function (c) {
      if (c.action === 'leave') { if (joined) leave(); return; }
      if (c.action === 'mute' || c.action === 'unmute') { if (joined && phone() && joined.muted !== (c.action === 'mute')) { joined.muted = !joined.muted; joinTalk(); renderAll(); } return; }
      if (c.action === 'join' && joined && voice && c.target && c.target.type === 'headset') joinNow(Number(c.target.id));
    },
    onChange: function () { renderAll(); }
  });
  function other() { if (joined) return null; var r = link.remote(); return r && r.joined ? r.joined : null; }
  function otherOn(id) { var o = other(); return !!(o && o.type === 'headset' && Number(o.id) === id); }
  function otherTalking(id) { var r = joined ? null : link.remote(); return !!(r && (r.talking === 'headset:' + id || (r.talkIds || []).indexOf(id) >= 0)); }
  // The call of another page that covers this headset through everybody or a group, or null.
  function otherCover(id) { var o = other(); return o && o.type !== 'headset' && (o.ids || []).indexOf(id) >= 0 ? o : null; }
  setInterval(function () { if (other()) renderAll(); }, 1000);
  function leave() {
    if (!joined) return;
    joined = null;
    if (voice && voice.talk && !voice.talk.target.announce) voice.stop();
    answerSync(); renderAll();
  }
  // The headset mic level of the Talk page sliders (levels of GET /api/voice/state) as a gain, 1 = as received.
  function micGain(lv, id) {
    if (!lv) return 1;
    var own = (lv.headsets || []).filter(function (h) { return h.id === id; })[0];
    var v = own && own.mic != null ? own.mic : lv.mic;
    return v == null ? 1 : Math.max(0, v) / 100;
  }
  function answerOpen(id) {
    var a = answer = { id: id, play: null, owned: false, until: 0, since: 0, ticks: 0, timer: setInterval(function () { answerTick(a); }, 100) };
    VC.api('GET', '/api/voice/state', undefined, 4000).then(function (r) {
      a.lv = (r.data || {}).levels || null;
      VC.setHush((r.data || {}).hushedIds);
      var on = ((r.data || {}).listens || []).filter(function (l) { return l.headsetId === id && l.micPath && l.state === 'active'; })[0];
      if (on) return on.micPath;
      var conf = ((r.data || {}).conferences || []).filter(function (c) { return !c.waiting && c.path && (c.headsets || []).some(function (h) { return h.id === id && h.state === 'ok'; }); })[0];
      if (conf) return conf.path;                          // in a conference: the player is heard there
      if (a !== answer) return '';
      a.owned = true;
      return VC.api('POST', '/api/voice/listen', { headsetId: id, on: true, operator: opName }, 40000).then(function (r2) {
        var d = r2.data || {};
        if (!r2.ok || !d.ok) { a.owned = false; throw new Error(d.error || ('HTTP ' + r2.status)); }
        return d.micPath;
      });
    }).then(function (path) {
      if (a !== answer) { answerRelease(a); return; }      // closed while it was starting
      if (path) a.play = VC.playMic(path, { cfg: function () { return cfg; }, reference: voice.output, gain: micGain(a.lv, id), headsetId: id });
    }).catch(function (e) {
      if (a !== answer) return;
      if (!answerFailed || !a.call) toast(t('PttNoAnswer', e.message || '?'));
      answerFailed = true;
      answerClose(); renderAll();
      setTimeout(function () { if (!answer && joined && joined.id === a.id) { answerSync(); renderAll(); } }, CALL_RETRY_MS);
    });
  }
  // A call has no release that ends it: look after the voice of the player and after the button.
  var noButtonSince = 0;
  function callGuard() {
    if (!joined) { noButtonSince = 0; return; }
    var now = Date.now(), a = answer, id = joined.id;
    if (a && a.play) {                                        // the stream ended (app or capture restarted): ask for it again
      if (a.play.playing()) { a.silentAt = 0; answerFailed = false; }
      else if (!a.silentAt) a.silentAt = now;
      else if (now - a.silentAt > CALL_SILENT_MS) { answer = null; clearInterval(a.timer); a.play.close(); answerSync(); if (a.owned && answer) answer.owned = true; }
    }
    if (buttons.some(function (b) { return b.id === id && b.el.isConnected; })) noButtonSince = 0;
    else if (!noButtonSince) noButtonSince = now;
    else if (now - noButtonSince > 3000) leave();             // its tile is gone: nobody could leave
  }
  function answerTick(a) {
    if (a !== answer) { clearInterval(a.timer); return; }
    // An announcement of any operator to this headset: the player is not heard here until it ends (state every 1.5 s).
    if (++a.ticks % 15 === 0 && !a.hushBusy) {
      a.hushBusy = true;
      VC.api('GET', '/api/voice/state', undefined, 4000).then(function (r) { a.hushBusy = false; if (r.ok && r.data) VC.setHush(r.data.hushedIds); }).catch(function () { a.hushBusy = false; });
    }
    var lv = a.play ? a.play.level() : 0;
    buttons.forEach(function (b) { if (b.id === a.id) b.ear.style.width = Math.round(lv * 100) + '%'; });
  }
  // Ends the Listen on the server, unless another page hears it too (ifUnused).
  function answerRelease(a) {
    if (!a.owned) return;
    a.owned = false;
    setTimeout(function () { if (!answer || answer.id !== a.id) VC.api('POST', '/api/voice/listen', { headsetId: a.id, on: false, ifUnused: true }, 15000).catch(function () {}); else answer.owned = true; }, 400);
  }
  function answerClose() {
    var a = answer;
    if (!a) return;
    answer = null;
    clearInterval(a.timer);
    if (a.play) { a.play.close(); answerRelease(a); }
  }

  // ---- show or hide the talk buttons (kept in this browser) ----------------------------------------
  var SHOW_KEY = 'vrhm-talk-buttons', toggles = [], modes = [], shown = true, pttOn = false;
  shown = false;                                   // voice is off until turned on on this page (ADR-0056)
  try { shown = localStorage.getItem(SHOW_KEY) === '1'; } catch (e) {}
  function renderToggles() {
    toggles.forEach(function (el) {
      el.hidden = !pttOn;
      el.style.display = pttOn ? '' : 'none';
      el.classList.toggle('active', shown);
      el.setAttribute('aria-pressed', shown ? 'true' : 'false');
      if (el.id === 'talk-toggle') el.style.color = shown ? 'var(--filter-active-bg)' : '';
      var tip = t(shown ? 'PttToggleHide' : 'PttToggleShow');
      el.title = tip; el.setAttribute('aria-label', tip);
    });
    modes.forEach(function (el) { el.hidden = !(pttOn && shown); });
  }
  // Voice turned on from another device over plain HTTP: the browser gives no microphone there, so reopen this
  // page over HTTPS (ADR-0057); the site then stays on HTTPS (relative links). Returns true when it navigates.
  var https = null;
  function toHttps() {
    var h = location.hostname;
    if (location.protocol !== 'http:' || micAvailable() || !https || !https.running || !https.port) return false;
    if (h === 'localhost' || /^127\./.test(h) || h === '[::1]') return false;
    location.href = 'https://' + h + ':' + https.port + location.pathname + location.search + location.hash;
    return true;
  }
  function bindToggle(el, modeEl) {
    if (!el || window.obsstudio) return;
    toggles.push(el);
    if (modeEl) { modes.push(modeEl); CM.bind(modeEl, { t: t }); }
    el.insertAdjacentHTML('afterbegin', ICON);
    if (el.classList.contains('action-btn')) el.firstChild.setAttribute('class', 'btn-icon');
    else { el.firstChild.setAttribute('width', '14'); el.firstChild.setAttribute('height', '14'); }
    el.addEventListener('click', function () {
      shown = !shown;
      try { localStorage.setItem(SHOW_KEY, shown ? '1' : '0'); } catch (e) {}
      if (shown && toHttps()) return;
      renderToggles(); renderAll(); readySync();
    });
    renderToggles();
    fetch('/api/voice/config').then(function (r) { return r.json(); }).then(function (d) {
      pttOn = !!(d.settings && d.settings.enabled);
      if (d.texts) texts = d.texts;
      CM.configure(d.settings);
      https = d.https || null;
      if (pttOn && shown && toHttps()) return;
      renderToggles(); readySync();
    }).catch(function () {});
  }

  function talking(b) { return !!(voice && voice.talk && voice.talk.key === 'headset:' + b.id); }
  function setLabel(el, span, text) { if (span.textContent !== text) span.textContent = text; }
  function render(b) {
    if (!phone()) { renderHold(b); return; }
    var cover = !joined ? otherCover(b.id) : null, oth = (!joined && otherOn(b.id)) || !!cover, jn = oth ? other() : joined;
    var me = !!(joined && joined.id === b.id) || oth, on = talking(b), air = on && voice.onAir(), el = b.el, el2 = b.el2;
    el.classList.remove('hold');
    // Talk buttons off (the toggle): nothing at all on the tiles, also for a call or a talk of another page.
    el.hidden = !shown || !(b.ready || me);
    el.classList.toggle('join', !me && !b.pending);
    el.classList.toggle('leave', me);
    el.classList.toggle('wait', !!b.pending || (me && on && !air && voice.talk.source === 'call'));
    el.classList.toggle('answer', me && !!(answer && answer.play));
    if (!me) b.ear.style.width = '0';
    var icon = me ? 'hangup' : 'phone';
    if (b.icon !== icon) { b.icon = icon; b.ico.innerHTML = CM.ICON[icon]; }
    el.setAttribute('aria-pressed', me ? 'true' : 'false');
    var label = cover ? t('InCallWith', cover.place || '') + ' ' + CM.duration(Date.now() - jn.at) : me ? t('LeaveCall') + ' ' + CM.duration(Date.now() - jn.at) : b.pending ? t('PttCalling') : t('JoinCall');
    var tip = cover ? t('InCallWithTip', cover.place || '') : me ? t('LeaveCall') : t('JoinCallTip'), dot = 'ptt-dot';
    if (air) {
      var h = voice.delivery.byId[b.id];
      if (h) { var info = VC.heardInfo(h.status, t); dot += ' ' + info.cls; tip = tip + ' - ' + info.txt; }
    }
    el.classList.toggle('air', (air && voice.talk.source === 'call') || (oth && otherTalking(b.id)));
    setLabel(el, b.label, label);
    if (b.dot.className !== dot) b.dot.className = dot;
    if (el.title !== tip) el.title = tip;
    var aria = label + ' - ' + tip;
    if (b.aria !== aria) { b.aria = aria; el.setAttribute('aria-label', aria); }
    // second button: Mute (phone call) or Hold to talk (walkie-talkie)
    el2.hidden = !me || !shown;
    if (!me || !shown) return;
    var ph = phone(), muted = ph && jn.muted;
    el2.classList.toggle('mute', ph); el2.classList.toggle('on', muted);
    el2.classList.toggle('hold', !ph); el2.classList.toggle('air', !ph && air);
    var icon2 = ph ? 'phone' : 'walkie';
    if (b.icon2 !== icon2) { b.icon2 = icon2; b.ico2.innerHTML = ph ? '' : CM.ICON.walkie; }
    var l2 = ph ? (muted ? '\uD83D\uDD07 ' + t('Muted') : '\uD83C\uDFA4 ' + t('Mute')) : (on ? t('HoldTalking') : t('HoldToTalk'));
    setLabel(el2, b.label2, l2);
    var tip2 = ph ? t('MuteTip') : t('HoldToTalkTip');
    if (el2.title !== tip2) { el2.title = tip2; el2.setAttribute('aria-label', l2 + ' - ' + tip2); }
    el2.setAttribute('aria-pressed', ph ? String(!!muted) : String(on));
  }
  // Walkie-talkie: one Hold to talk button, red while on air; the player is heard while it is held.
  function renderHold(b) {
    var on = talking(b), air = (on && voice.onAir()) || otherTalking(b.id), el = b.el;
    el.hidden = !shown || (!b.ready && !on);
    b.el2.hidden = true;
    el.classList.remove('join', 'leave'); el.classList.add('hold');
    el.classList.toggle('air', air);
    el.classList.toggle('wait', on && !air);
    el.classList.toggle('answer', on && !!(answer && answer.play));
    if (b.icon !== 'walkie') { b.icon = 'walkie'; b.ico.innerHTML = CM.ICON.walkie; }
    var label = on ? t('HoldTalking') : t('HoldToTalk'), tip = t('HoldToTalkTip'), dot = 'ptt-dot';
    if (air) { var h = voice.delivery.byId[b.id]; if (h) { var info = VC.heardInfo(h.status, t); dot += ' ' + info.cls; tip = tip + ' - ' + info.txt; } }
    setLabel(el, b.label, label);
    if (b.dot.className !== dot) b.dot.className = dot;
    if (el.title !== tip) el.title = tip;
    el.setAttribute('aria-pressed', on ? 'true' : 'false');
    var aria = label + ' - ' + tip;
    if (b.aria !== aria) { b.aria = aria; el.setAttribute('aria-label', aria); }
  }
  // Instant press: the voice path is kept ready on the headsets of this page while voice is on here.
  function readySync() {
    if (!voice) { if (pttOn && shown && micAvailable() && buttons.some(function (b) { return b.ready; })) load().then(readySync).catch(function () {}); return; }
    voice.ready(pttOn && shown ? buttons.filter(function (b) { return b.ready && b.el.isConnected; }).map(function (b) { return b.id; }) : []);
  }
  function renderAll() {
    buttons = buttons.filter(function (b) { if (b.el.isConnected) return true; if (b.el2.parentNode) b.el2.parentNode.removeChild(b.el2); return false; });
    buttons.forEach(render);
    link.publish();
  }

  function press(b) {
    if (!phone()) { holdDown(b); return; }
    if (joined && joined.id === b.id) { leave(); return; }
    if (otherOn(b.id) || otherCover(b.id)) { link.send({ action: 'leave' }); return; }
    join(b);
  }
  // Walkie-talkie: hear the player and open the microphone while held.
  function holdDown(b) {
    if (!micAvailable()) { window.open('/vrhm_talk.html', '_blank'); return; }
    b.held = true;
    load().then(function () {
      if (!b.held) return;
      if (joined && joined.id !== b.id) leave();
      joined = { id: b.id, muted: false, at: Date.now(), hold: true };
      answerFailed = false;
      answerSync();
      voice.start({ type: 'headset', id: b.id }, 'hold');
      renderAll();
    }).catch(function () { b.held = false; toast('Server unreachable'); });
  }
  function holdUp(b) {
    if (!b.held) return;
    b.held = false;
    if (talking(b) && voice.talk.source === 'hold') voice.stop();
    // PTT.answer_tail_sec (default 0): the player stays heard that long after the release.
    var tail = Math.min(60, Math.max(0, parseFloat(cfg.settings && cfg.settings.answerTailSec) || 0)) * 1000, j = joined;
    if (j && j.hold && j.id === b.id) { if (tail) setTimeout(function () { if (joined === j && !b.held) leave(); }, tail); else leave(); }
  }
  // Second button: Mute toggles at once; Hold to talk opens the microphone while held.
  function press2(b) {
    if (!joined && (otherOn(b.id) || otherCover(b.id))) { if (phone()) link.send({ action: other().muted ? 'unmute' : 'mute' }); return; }
    if (!joined || joined.id !== b.id || !voice) return;
    if (phone()) { joined.muted = !joined.muted; joinTalk(); renderAll(); return; }
    b.held = true;
    voice.start({ type: 'headset', id: b.id }, 'hold');
  }
  function release2(b) {
    if (!b.held) return;
    b.held = false;
    if (talking(b) && voice.talk.source === 'hold') voice.stop();
  }
  function attach(el, id) {
    var b = { el: el, id: id, ready: false, held: false };
    el.type = 'button';
    el.classList.add('ptt-btn');
    el.innerHTML = '<span class="ptt-ico"></span><span class="ptt-dot"></span><span></span><span class="ptt-ear"><i></i></span>';
    b.ico = el.children[0]; b.dot = el.children[1]; b.label = el.children[2]; b.ear = el.children[3].firstChild;
    var el2 = b.el2 = document.createElement('button');
    el2.type = 'button'; el2.className = 'ptt-btn ptt-btn2'; el2.hidden = true;
    el2.innerHTML = '<span class="ptt-ico"></span><span></span>';
    b.ico2 = el2.children[0]; b.label2 = el2.children[1];
    el.insertAdjacentElement('afterend', el2);
    el2.addEventListener('pointerdown', function (e) {
      if (e.button > 0) return;
      e.preventDefault(); e.stopPropagation();
      try { el2.setPointerCapture(e.pointerId); } catch (x) {}
      press2(b);
    });
    ['pointerup', 'pointercancel', 'lostpointercapture', 'blur'].forEach(function (ev) { el2.addEventListener(ev, function () { release2(b); }); });
    ['click', 'dblclick', 'contextmenu', 'dragstart'].forEach(function (ev) { el2.addEventListener(ev, function (e) { e.preventDefault(); e.stopPropagation(); }); });
    el2.addEventListener('keydown', function (e) { if (e.key !== 'Enter' && e.key !== ' ') return; e.preventDefault(); e.stopPropagation(); if (!e.repeat) press2(b); });
    el2.addEventListener('keyup', function (e) { if (e.key !== 'Enter' && e.key !== ' ') return; e.preventDefault(); e.stopPropagation(); release2(b); });
    el.addEventListener('pointerenter', function () { if (micAvailable()) load().then(function () { voice.prepare(); }).catch(function () {}); });
    el.addEventListener('pointerdown', function (e) {
      if (e.button > 0) return;
      e.preventDefault(); e.stopPropagation();
      try { el.setPointerCapture(e.pointerId); } catch (x) {}
      press(b);
    });
    ['pointerup', 'pointercancel', 'lostpointercapture', 'blur'].forEach(function (ev) { el.addEventListener(ev, function () { holdUp(b); }); });
    ['click', 'dblclick', 'contextmenu', 'dragstart'].forEach(function (ev) { el.addEventListener(ev, function (e) { e.preventDefault(); e.stopPropagation(); }); });
    el.addEventListener('keydown', function (e) { if (e.key !== 'Enter' && e.key !== ' ') return; e.preventDefault(); e.stopPropagation(); if (!e.repeat) press(b); });
    el.addEventListener('keyup', function (e) { if (e.key !== 'Enter' && e.key !== ' ') return; e.preventDefault(); e.stopPropagation(); holdUp(b); });
    buttons.push(b);
    return b;
  }
  function releaseHeld() { buttons.forEach(release2); buttons.forEach(holdUp); }
  window.addEventListener('blur', releaseHeld);
  document.addEventListener('visibilitychange', function () { if (document.hidden) releaseHeld(); });   // a joined call goes on in another tab
  // A walkie / phone change (here or in another page of this browser) keeps the call: only the microphone follows the mode.
  CM.onChange(function () { joinTalk(); renderAll(); });
  window.addEventListener('pagehide', function () {
    if (answer && answer.play) answer.play.close();
    if (answer && answer.owned && navigator.sendBeacon) { try { navigator.sendBeacon('/api/voice/listen', new Blob([JSON.stringify({ headsetId: answer.id, on: false, ifUnused: true })], { type: 'application/json' })); } catch (e) {} }
    if (voice) voice.close();
  });

  window.PttButton = {
    bindToggle: bindToggle,
    update: function (el, id, ready) {
      if (!el || window.obsstudio) return;         // never in an OBS browser source
      if (!document.getElementById('ptt-btn-css')) { var st = document.createElement('style'); st.id = 'ptt-btn-css'; st.textContent = CSS; document.head.appendChild(st); }
      var b = null;
      for (var i = 0; i < buttons.length; i++) if (buttons[i].el === el) b = buttons[i];
      if (!b) b = attach(el, Number(id));
      var was = b.ready;
      b.ready = !!ready;
      if (was !== b.ready) readySync();
      if (b.ready && !texts.JoinCall && micAvailable()) load().catch(function () {});
      render(b);
    }
  };
})();
