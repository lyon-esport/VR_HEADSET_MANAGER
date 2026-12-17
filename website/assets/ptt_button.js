/*
 * ptt_button.js - push to talk button of the capture pages (video_monitor.html tiles and <name>[video].html).
 * ASCII only. Needs nothing until a button is ready: voice_client.js, the configuration and the texts are then
 * loaded once, and one voice client is shared by every button of the page.
 *
 *   PttButton.update(button, headsetId, ready)    // on every status poll
 *   PttButton.bindToggle(toggleButton, modeEl)    // button that shows or hides the talk buttons of the page,
 *                                                 // and the walkie-talkie / phone call switch (call_mode.js)
 *
 * The talk goes both ways: while the operator talks, the microphone of that headset plays here. Walkie-talkie: hold
 * to talk; the player stays on until they have been quiet for PTT.answer_tail_sec after the release (a green
 * "Listening" button). Phone call: press once, both hear each other until "Hang up".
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
    '.ptt-btn.hear{background:#15803d;border-color:#86efac}.ptt-btn .ptt-ear{display:none;width:34px;height:6px;border-radius:3px;background:rgba(0,0,0,0.45);overflow:hidden;flex:none}' +
    '.ptt-btn.answer .ptt-ear{display:block}.ptt-btn .ptt-ear i{display:block;height:100%;width:0;background:#4ade80}.ptt-btn.hear .ptt-ear i{background:#fff}' +
    '.ptt-btn.air .ptt-dot{display:block;background:#fbbf24}.ptt-btn.air .ptt-dot.ok{background:#22c55e;box-shadow:0 0 0 2px #fff}.ptt-btn.air .ptt-dot.bad{background:#111;box-shadow:0 0 0 2px #fff}' +
    '#ptt-btn-toast{position:fixed;left:50%;bottom:70px;transform:translateX(-50%);z-index:10001;max-width:90vw;padding:10px 18px;border-radius:8px;background:#222;border:1px solid #ef4444;color:#eee;font:14px system-ui,sans-serif}';
  var EN = {
    PttToggleHide: 'Hide the talk buttons', PttToggleShow: 'Show the talk buttons',
    PttHeadset: 'Talk', OnAir: 'ON AIR', PttButtonHold: 'Hold to talk to this headset', PttCall: 'Call', PttCalling: 'Calling...', PttHangUp: 'Hang up',
    PttButtonCall: 'Call this headset: you hear each other until you hang up', PttButtonHangUp: 'End the call', CallEnded: 'The call was ended.',
    PttHearing: 'Listening', PttHearingTip: 'You hear the player. It stops by itself a few seconds after the last word. Press to talk again.', PttNoAnswer: 'You cannot hear this player: {0}',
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
  function onCall() { return !!(voice && voice.talk && voice.talk.source === 'call'); }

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
        onTalk: function () { answerSync(); renderAll(); }, onConn: renderAll, onDelivery: function () { callGuard(); renderAll(); },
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
  var answer = null, ANSWER_MAX_MS = 30000, ANSWER_VOICE = 0.3;      // 0.3 = -42 dB: the player speaks
  function tailMs() { var s = (cfg.settings || {}).answerTailSec; return 1000 * (s == null ? 5 : s); }
  function answerSync() {
    var tg = voice.talk && voice.talk.target;
    if (tg && tg.type === 'headset') { if (!answer || answer.id !== tg.id) { answerClose(); answerOpen(tg.id); } answer.until = 0; answer.call = onCall(); }
    else if (answer && answer.call) answerClose();            // hung up: nothing more is heard
    else if (answer && !answer.until) { answer.since = Date.now(); answer.until = answer.since + tailMs(); }
  }
  function answerOpen(id) {
    var a = answer = { id: id, play: null, owned: false, until: 0, since: 0, timer: setInterval(function () { answerTick(a); }, 100) };
    VC.api('GET', '/api/voice/state', undefined, 4000).then(function (r) {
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
      if (path) a.play = VC.playMic(path, { cfg: function () { return cfg; }, reference: voice.output });
    }).catch(function (e) {
      if (a !== answer) return;
      if (!answerFailed || !a.call) toast(t('PttNoAnswer', e.message || '?'));
      answerFailed = true;
      answerClose(); renderAll();
      if (a.call) setTimeout(function () { if (!answer && onCall()) { answerSync(); renderAll(); } }, CALL_RETRY_MS);
    });
  }
  // A call has no release that ends it: look after the voice of the player and after the button.
  var noButtonSince = 0;
  function callGuard() {
    if (!onCall()) { noButtonSince = 0; answerFailed = false; return; }
    var now = Date.now(), a = answer, id = voice.talk.target.id;
    if (a && a.play) {                                        // the stream ended (app or capture restarted): ask for it again
      if (a.play.playing()) { a.silentAt = 0; answerFailed = false; }
      else if (!a.silentAt) a.silentAt = now;
      else if (now - a.silentAt > CALL_SILENT_MS) { answer = null; clearInterval(a.timer); a.play.close(); answerSync(); if (a.owned && answer) answer.owned = true; }
    }
    if (buttons.some(function (b) { return b.id === id && b.el.isConnected; })) noButtonSince = 0;
    else if (!noButtonSince) noButtonSince = now;
    else if (now - noButtonSince > 3000) voice.stop();        // its tile is gone: nobody could hang up
  }
  function answerTick(a) {
    if (a !== answer) { clearInterval(a.timer); return; }
    var lv = a.play ? a.play.level() : 0, now = Date.now();
    buttons.forEach(function (b) { if (b.id === a.id) b.ear.style.width = Math.round(lv * 100) + '%'; });
    if (!a.until) return;
    if (lv > ANSWER_VOICE && now - a.since < ANSWER_MAX_MS) a.until = Math.max(a.until, now + tailMs());
    if (now >= a.until) { answerClose(); renderAll(); }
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
  try { shown = localStorage.getItem(SHOW_KEY) !== '0'; } catch (e) {}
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
      renderToggles(); renderAll();
    });
    renderToggles();
    fetch('/api/voice/config').then(function (r) { return r.json(); }).then(function (d) {
      pttOn = !!(d.settings && d.settings.enabled);
      if (d.texts) texts = d.texts;
      CM.configure(d.settings);
      renderToggles();
    }).catch(function () {});
  }

  function talking(b) { return !!(voice && voice.talk && voice.talk.key === 'headset:' + b.id); }
  function render(b) {
    var on = talking(b), air = on && voice.onAir(), el = b.el;
    var hear = !!answer && answer.id === b.id;
    el.hidden = !((b.ready && shown) || on || hear);
    el.classList.toggle('answer', hear && !!(answer.play || on));
    el.classList.toggle('hear', hear && !on);
    if (!hear) b.ear.style.width = '0';
    var call = on ? voice.talk.source === 'call' : (phone() && !hear), icon = call ? (on ? 'hangup' : 'phone') : 'walkie';
    if (b.icon !== icon) { b.icon = icon; b.ico.innerHTML = CM.ICON[icon]; }
    el.classList.toggle('call', call && !on && !b.pending);
    el.classList.toggle('wait', (on && !air) || !!b.pending);
    el.classList.toggle('air', air);
    el.setAttribute('aria-pressed', on ? 'true' : 'false');
    var name = call ? t(air ? 'PttHangUp' : on || b.pending ? 'PttCalling' : 'PttCall') : air ? t('OnAir') : t(hear && !on ? 'PttHearing' : 'PttHeadset');
    var label = call && air ? name + ' ' + CM.duration(Date.now() - voice.talk.pressedAt) : name;
    var tip = t(call ? (on ? 'PttButtonHangUp' : 'PttButtonCall') : hear && !on ? 'PttHearingTip' : phone() ? 'PttButtonCall' : 'PttButtonHold'), dot = 'ptt-dot', aria;
    if (air) {
      var h = voice.delivery.byId[b.id];
      if (h) { var info = VC.heardInfo(h.status, t); dot += ' ' + info.cls; tip = call ? tip + ' - ' + info.txt : info.txt; }
    }
    if (b.label.textContent !== label) b.label.textContent = label;
    if (b.dot.className !== dot) b.dot.className = dot;
    aria = name + ' - ' + tip;
    if (el.title !== tip) el.title = tip;
    if (b.aria !== aria) { b.aria = aria; el.setAttribute('aria-label', aria); }
  }
  function renderAll() { buttons = buttons.filter(function (b) { return b.el.isConnected; }); buttons.forEach(render); }

  function press(b) {
    if (!micAvailable()) { window.open('/vrhm_talk.html', '_blank'); return; }
    b.held = true;
    b.pending = phone() && !talking(b);                       // the first press loads the voice client
    render(b);
    load().then(function () {
      b.pending = false;
      if (onCall() && talking(b)) { voice.stop(); return; }
      if (!phone() && !b.held) return;             // released while loading
      voice.start({ type: 'headset', id: b.id }, phone() ? 'call' : 'hold');
    }).catch(function () { b.pending = false; render(b); toast('Server unreachable'); });
  }
  function release(b) {
    if (!b.held) return;
    b.held = false;
    if (talking(b) && !onCall()) voice.stop();
  }
  function attach(el, id) {
    var b = { el: el, id: id, ready: false, held: false };
    el.type = 'button';
    el.classList.add('ptt-btn');
    el.innerHTML = '<span class="ptt-ico"></span><span class="ptt-dot"></span><span></span><span class="ptt-ear"><i></i></span>';
    b.ico = el.children[0]; b.dot = el.children[1]; b.label = el.children[2]; b.ear = el.children[3].firstChild;
    el.addEventListener('pointerenter', function () { if (micAvailable()) load().then(function () { voice.prepare(); }).catch(function () {}); });
    el.addEventListener('pointerdown', function (e) {
      if (e.button > 0) return;
      e.preventDefault(); e.stopPropagation();
      try { el.setPointerCapture(e.pointerId); } catch (x) {}
      press(b);
    });
    ['pointerup', 'pointercancel', 'lostpointercapture', 'blur'].forEach(function (ev) { el.addEventListener(ev, function () { release(b); }); });
    ['click', 'dblclick', 'contextmenu', 'dragstart'].forEach(function (ev) { el.addEventListener(ev, function (e) { e.preventDefault(); e.stopPropagation(); }); });
    el.addEventListener('keydown', function (e) { if (e.key !== 'Enter' && e.key !== ' ') return; e.preventDefault(); e.stopPropagation(); if (!e.repeat) press(b); });
    el.addEventListener('keyup', function (e) { if (e.key !== 'Enter' && e.key !== ' ') return; e.preventDefault(); e.stopPropagation(); release(b); });
    buttons.push(b);
    return b;
  }
  function releaseHeld() { buttons.forEach(release); }
  window.addEventListener('blur', releaseHeld);
  document.addEventListener('visibilitychange', function () { if (document.hidden) { releaseHeld(); if (voice && !onCall()) voice.stop(); } });   // a call goes on in another tab
  CM.onChange(function (here) { if (here && voice && voice.talk) voice.stop(); renderAll(); });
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
      b.ready = !!ready;
      if (b.ready && !texts.PttHeadset && micAvailable()) load().catch(function () {});
      render(b);
    }
  };
})();
