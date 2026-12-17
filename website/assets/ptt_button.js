/*
 * ptt_button.js - push to talk button of the capture pages (video_monitor.html tiles and <name>[video].html).
 * ASCII only. Needs nothing until a button is ready: voice_client.js, the configuration and the texts are then
 * loaded once, and one voice client is shared by every button of the page.
 *
 *   PttButton.update(button, headsetId, ready)    // on every status poll
 *
 * ready = the ptt_ready field of /api/headsets-status and /api/headset-status. The button is hidden while it is
 * false (a running talk keeps it until it ends). Hold to talk, or press once to start and once more to stop when
 * the latch mode is on in the configuration. Colours: amber = opening, red = on air, then the dot turns green
 * when the headset really plays the voice and stays red when it does not.
 * Without a microphone API (plain HTTP page on another device) the button opens the Talk page, which leads to HTTPS.
 */
(function () {
  'use strict';
  var ICON = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">' +
    '<line x1="9" y1="8" x2="9" y2="2"/><line x1="15" y1="8" x2="15" y2="5"/><rect x="6" y="8" width="12" height="14" rx="2"/><rect x="9" y="11" width="6" height="3"/>' +
    '<line x1="9.5" y1="17" x2="14.5" y2="17"/><line x1="9.5" y1="19.5" x2="14.5" y2="19.5"/></svg>';
  var CSS = '.ptt-btn{display:inline-flex;align-items:center;gap:6px;min-width:44px;min-height:36px;padding:4px 14px;border-radius:999px;' +
    'border:1px solid rgba(255,255,255,0.35);background:rgba(0,0,0,0.65);color:#fff;font:700 14px system-ui,-apple-system,"Segoe UI",sans-serif;' +
    'cursor:pointer;user-select:none;-webkit-user-select:none;-webkit-touch-callout:none;touch-action:none;white-space:nowrap}' +
    '.ptt-btn[hidden]{display:none!important}.ptt-btn svg{width:18px;height:18px;flex:none}' +
    '.ptt-btn:hover{border-color:#3b82f6}.ptt-btn:focus-visible{outline:3px solid #3b82f6;outline-offset:2px}' +
    '.ptt-btn .ptt-dot{display:none;width:10px;height:10px;border-radius:50%;background:#fff;flex:none}' +
    '.ptt-btn.wait{background:#b45309;border-color:#f59e0b}.ptt-btn.air{background:#dc2626;border-color:#fca5a5}' +
    '.ptt-btn.air .ptt-dot{display:block;background:#fbbf24}.ptt-btn.air .ptt-dot.ok{background:#22c55e;box-shadow:0 0 0 2px #fff}.ptt-btn.air .ptt-dot.bad{background:#111;box-shadow:0 0 0 2px #fff}' +
    '#ptt-btn-toast{position:fixed;left:50%;bottom:70px;transform:translateX(-50%);z-index:10001;max-width:90vw;padding:10px 18px;border-radius:8px;background:#222;border:1px solid #ef4444;color:#eee;font:14px system-ui,sans-serif}';
  var EN = {
    PttHeadset: 'Talk', OnAir: 'ON AIR', PttButtonHold: 'Hold to talk to this headset', PttButtonLatch: 'Press to talk to this headset, press again to stop',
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
  function latch() { var v = null; try { v = localStorage.getItem('vrhm-talk-latch'); } catch (e) {} return v === null ? !!(cfg.settings && cfg.settings.latchMode) : v === '1'; }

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
      cfg = r[0].data || {}; texts = cfg.texts || {}; opName = r[1].name;
      voice = VC.create({
        t: t, toast: toast, cfg: function () { return cfg; }, operator: function () { return opName; },
        onTalk: renderAll, onConn: renderAll, onDelivery: renderAll,
        onGuard: function (s) { if (s.active && voice.talk && !voice.talk.warned) { voice.talk.warned = true; toast(t('LoopWarn')); } },
        idleCloseMs: 300000
      });
      setInterval(function () { if (!voice.talk) VC.claimName(opName, '').then(function (n) { opName = n.name; }).catch(function () {}); }, 300000);
      renderAll();
    });
    loading.catch(function () { setTimeout(function () { loading = null; }, 5000); });
    return loading;
  }

  function talking(b) { return !!(voice && voice.talk && voice.talk.key === 'headset:' + b.id); }
  function render(b) {
    var on = talking(b), air = on && voice.onAir(), el = b.el;
    el.hidden = !(b.ready || on);
    el.classList.toggle('wait', on && !air);
    el.classList.toggle('air', air);
    el.setAttribute('aria-pressed', on ? 'true' : 'false');
    var label = air ? t('OnAir') : t('PttHeadset'), tip = t(latch() ? 'PttButtonLatch' : 'PttButtonHold'), dot = 'ptt-dot';
    if (air) {
      var h = voice.delivery.byId[b.id];
      if (h) { var info = VC.heardInfo(h.status, t); dot += ' ' + info.cls; tip = info.txt; }
    }
    if (b.label.textContent !== label) b.label.textContent = label;
    if (b.dot.className !== dot) b.dot.className = dot;
    if (el.title !== tip) { el.title = tip; el.setAttribute('aria-label', label + ' - ' + tip); }
  }
  function renderAll() { buttons = buttons.filter(function (b) { return b.el.isConnected; }); buttons.forEach(render); }

  function press(b) {
    if (!micAvailable()) { window.open('/vrhm_talk.html', '_blank'); return; }
    b.held = true;
    load().then(function () {
      if (latch() && talking(b)) { b.held = false; voice.stop(); return; }
      if (!latch() && !b.held) return;             // released while loading
      voice.start({ type: 'headset', id: b.id }, latch() ? 'latch' : 'hold');
    }).catch(function () { toast('Server unreachable'); });
  }
  function release(b) {
    if (!b.held) return;
    b.held = false;
    if (voice && !latch() && talking(b)) voice.stop();
  }
  function attach(el, id) {
    var b = { el: el, id: id, ready: false, held: false };
    el.type = 'button';
    el.classList.add('ptt-btn');
    el.innerHTML = ICON + '<span class="ptt-dot"></span><span></span>';
    b.dot = el.children[1]; b.label = el.children[2];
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
  document.addEventListener('visibilitychange', function () { if (document.hidden) { releaseHeld(); if (voice) voice.stop(); } });
  window.addEventListener('pagehide', function () { if (voice) voice.close(); });

  window.PttButton = {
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
