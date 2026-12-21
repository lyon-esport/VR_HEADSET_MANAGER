/*
 * call_mode.js - how the talk buttons work, shared by the Talk page (vrhm_talk.js) and the capture pages (ptt_button.js).
 *   walkie = hold to talk, release to stop          phone = press once for a two-way call, press again to hang up
 * Kept in the browser; the other open pages follow at once. ASCII only.
 *
 *   CallMode.get() -> 'walkie' | 'phone'            CallMode.configure(settings)    // default of the server (latchMode)
 *   CallMode.onChange(function (here) {...})        // here = changed on this page
 *   CallMode.bind(el, { t: t, text: true })         // draws the switch in el; text = name and hint of the active mode
 *   CallMode.duration(ms) -> '1:05'                 CallMode.ICON.walkie | phone | hangup
 *   CallMode.link({ operator, get, onCommand, onChange }) -> { publish(), remote(), send(cmd) }
 *     One live call per operator in this browser: every open page (Talk page, capture pages, same origin) tells the
 *     others its call (get() -> { joined: {type,id,muted,at,hold} | null, talking: 'headset:3' | '' }) over the
 *     BroadcastChannel 'vrhm-call'. remote() = the call of another page with the same operator name (or null);
 *     send({action: 'leave' | 'mute' | 'unmute' | 'join', target}) asks that page, which owns the microphone, to do it.
 *     A page that closes says so; one silent for 6 s is forgotten.
 */
(function () {
  'use strict';
  var KEY = 'vrhm-call-mode', chosen = '', fallback = 'walkie', views = [], listeners = [];
  var HANDSET = '<path d="M22 16.92v3a2 2 0 0 1-2.18 2 19.79 19.79 0 0 1-8.63-3.07 19.5 19.5 0 0 1-6-6 19.79 19.79 0 0 1-3.07-8.67A2 2 0 0 1 4.11 2h3a2 2 0 0 1 2 1.72 12.84 12.84 0 0 0 .7 2.81 2 2 0 0 1-.45 2.11L8.09 9.91a16 16 0 0 0 6 6l1.27-1.27a2 2 0 0 1 2.11-.45 12.84 12.84 0 0 0 2.81.7A2 2 0 0 1 22 16.92z"/>';
  function svg(inner) { return '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">' + inner + '</svg>'; }
  var ICON = {
    walkie: svg('<line x1="9" y1="8" x2="9" y2="2"/><line x1="15" y1="8" x2="15" y2="5"/><rect x="6" y="8" width="12" height="14" rx="2"/><rect x="9" y="11" width="6" height="3"/>' +
      '<line x1="9.5" y1="17" x2="14.5" y2="17"/><line x1="9.5" y1="19.5" x2="14.5" y2="19.5"/>'),
    phone: svg('<path d="M15.05 5A5 5 0 0 1 19 8.95"/><path d="M15.05 1A9 9 0 0 1 23 8.94"/>' + HANDSET),
    hangup: svg('<g transform="rotate(135 12 12)">' + HANDSET + '</g>')
  };
  var EN = {
    CallModeLabel: 'Call mode', ModeWalkie: 'Walkie-talkie', ModeWalkieHint: 'Hold to talk',
    ModePhone: 'Phone call', ModePhoneHint: 'Click to open, both ways'
  };
  var MODES = [['walkie', 'ModeWalkie'], ['phone', 'ModePhone']];
  var CSS = '.cm{display:inline-flex;align-items:center;gap:14px}.cm[hidden]{display:none!important}' +
    '.cm-pill{display:inline-flex;gap:4px;padding:4px;border-radius:999px;background:#30343b;flex:none}' +
    '.cm-pill button{display:flex;align-items:center;justify-content:center;width:52px;height:44px;padding:0;margin:0;border:0;border-radius:999px;background:transparent;color:#a5acb8;cursor:pointer}' +
    '.cm-pill button:hover{color:#fff}.cm-pill button[aria-pressed=true]{background:#565d69;color:#bfdbfe;box-shadow:0 1px 3px rgba(0,0,0,0.5)}' +
    '.cm-pill button:focus-visible{outline:3px solid #3b82f6;outline-offset:1px}.cm-pill svg{width:24px;height:24px}' +
    '[data-theme=light] .cm:not(.dark) .cm-pill{background:#e5e8ec}[data-theme=light] .cm:not(.dark) .cm-pill button{color:#4b5563}' +
    '[data-theme=light] .cm:not(.dark) .cm-pill button:hover{color:#111827}' +
    '[data-theme=light] .cm:not(.dark) .cm-pill button[aria-pressed=true]{background:#fff;color:#1d4ed8;box-shadow:0 1px 3px rgba(0,0,0,0.18)}' +
    '.cm-text{display:flex;flex-direction:column;gap:2px;min-width:150px;font-size:14px;line-height:1.25}.cm-text strong{font-size:15px}.cm-text span{color:var(--text2,#9aa3af)}' +
    '.cm.small .cm-pill{padding:2px;gap:2px}.cm.small .cm-pill button{width:32px;height:26px}.cm.small svg{width:16px;height:16px}' +
    '.cm.column .cm-pill{flex-direction:column;border-radius:17px}.cm.column .cm-pill button{width:28px;height:30px}' +
    '@media (pointer:coarse){.cm.small .cm-pill button{width:44px;height:44px}.cm.small svg{width:20px;height:20px}}';

  function valid(m) { return m === 'walkie' || m === 'phone' ? m : ''; }
  function read() { try { chosen = valid(localStorage.getItem(KEY)); } catch (e) {} }
  function get() { return chosen || fallback; }
  function draw(v) {
    var m = get(), t = function (k) { var s = v.t ? v.t(k) : ''; return s && s !== k ? s : EN[k]; };
    v.group.setAttribute('aria-label', t('CallModeLabel'));
    MODES.forEach(function (x, i) {
      var b = v.buttons[i], name = t(x[1]), tip = name + ' - ' + t(x[1] + 'Hint');
      b.setAttribute('aria-pressed', m === x[0] ? 'true' : 'false');
      if (b.title !== tip) { b.title = tip; b.setAttribute('aria-label', tip); }
      if (v.name && m === x[0]) { v.name.textContent = name; v.hint.textContent = t(x[1] + 'Hint'); }
    });
  }
  function changed(here) { views.forEach(draw); listeners.forEach(function (fn) { fn(here); }); }
  function set(m) {
    if (!valid(m) || m === get()) return;
    chosen = m;
    try { localStorage.setItem(KEY, m); } catch (e) {}
    changed(true);
  }
  function bind(el, opt) {
    if (!document.getElementById('cm-css')) { var st = document.createElement('style'); st.id = 'cm-css'; st.textContent = CSS; document.head.appendChild(st); }
    el.classList.add('cm');
    el.innerHTML = '<div class="cm-pill" role="group">' + MODES.map(function (x) { return '<button type="button">' + ICON[x[0]] + '</button>'; }).join('') + '</div>' +
      (opt.text ? '<div class="cm-text" aria-live="polite"><strong></strong><span></span></div>' : '');
    var v = { t: opt.t, group: el.firstChild, buttons: el.firstChild.children, name: el.querySelector('.cm-text strong'), hint: el.querySelector('.cm-text span') };
    MODES.forEach(function (x, i) { v.buttons[i].addEventListener('click', function () { set(x[0]); }); });
    views.push(v);
    draw(v);
  }
  // ---- the live call shared by the open pages of this browser ---------------------------------------
  var LINK_BEAT_MS = 2000, LINK_LOST_MS = 6000;
  function link(opt) {
    var self = Math.random().toString(36).slice(2, 10), peers = {}, ch = null, last = '';
    try { ch = new BroadcastChannel('vrhm-call'); } catch (e) { ch = null; }
    function op() { try { return String(opt.operator() || ''); } catch (e) { return ''; } }
    // Inside the Video Monitor dock the parent page may be another origin (HTTP page, HTTPS Talk page): BroadcastChannel
    // does not cross origins, so the call state also goes to the parent window (talk_dock.js reads it).
    var framed = false; try { framed = window.parent && window.parent !== window; } catch (e) { framed = false; }
    function post(m) {
      m.from = self; m.op = op();
      if (ch) { try { ch.postMessage(m); } catch (e) {} }
      if (framed && (m.kind === 'state' || m.kind === 'gone')) { try { window.parent.postMessage({ vrhmCall: 1, kind: m.kind, from: m.from, joined: m.joined || null }, '*'); } catch (e) {} }
    }
    function changed2() { if (opt.onChange) { try { opt.onChange(); } catch (e) {} } }
    function publish(force) {
      var s = {};
      try { s = opt.get() || {}; } catch (e) {}
      var m = { kind: 'state', joined: s.joined || null, talking: s.talking || '' }, sig = JSON.stringify([m.joined, m.talking, op()]);
      if (!force && sig === last) return;
      last = sig; post(m);
    }
    function prune() {
      var now = Date.now(), gone = false;
      Object.keys(peers).forEach(function (k) { if (now - peers[k].seen > LINK_LOST_MS) { delete peers[k]; gone = true; } });
      return gone;
    }
    function remote() {
      prune();
      var best = null, o = op();
      Object.keys(peers).forEach(function (k) {
        var p = peers[k];
        if (p.op !== o || !(p.joined || p.talking)) return;
        if (!best || ((p.joined && p.joined.at) || 0) > ((best.joined && best.joined.at) || 0)) best = p;
      });
      return best;
    }
    if (ch) ch.onmessage = function (e) {
      var m = e.data || {};
      if (!m.from || m.from === self) return;
      if (m.kind === 'state') {
        var old = peers[m.from], was = old ? JSON.stringify([old.joined, old.talking, old.op]) : '';
        peers[m.from] = { from: m.from, op: m.op, joined: m.joined || null, talking: m.talking || '', seen: Date.now() };
        if (JSON.stringify([m.joined || null, m.talking || '', m.op]) !== was) changed2();
      } else if (m.kind === 'gone') { if (peers[m.from]) { delete peers[m.from]; changed2(); } }
      else if (m.kind === 'hello') publish(true);
      else if (m.kind === 'cmd' && m.to === self && m.op === op() && opt.onCommand) { try { opt.onCommand(m.cmd || {}); } catch (x) {} }
    };
    setInterval(function () { publish(true); if (prune()) changed2(); }, LINK_BEAT_MS);
    window.addEventListener('pagehide', function () { post({ kind: 'gone' }); });
    post({ kind: 'hello' });
    return {
      publish: function () { publish(false); },
      remote: remote,
      send: function (cmd) { var r = remote(); if (!r) return false; post({ kind: 'cmd', to: r.from, cmd: cmd }); return true; }
    };
  }

  read();
  window.addEventListener('storage', function (e) { if (e.key === KEY || e.key === null) { var was = get(); read(); if (get() !== was) changed(false); } });

  window.CallMode = {
    get: get, set: set, bind: bind, ICON: ICON, link: link,
    configure: function (s) { fallback = s && s.latchMode ? 'phone' : 'walkie'; changed(false); },
    onChange: function (fn) { listeners.push(fn); },
    duration: function (ms) { var s = Math.max(0, Math.floor(ms / 1000)); return Math.floor(s / 60) + ':' + ('0' + s % 60).slice(-2); }
  };
})();
