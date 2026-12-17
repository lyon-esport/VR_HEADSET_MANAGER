/*
 * call_mode.js - how the talk buttons work, shared by the Talk page (vrhm_talk.js) and the capture pages (ptt_button.js).
 *   walkie = hold to talk, release to stop          phone = press once for a two-way call, press again to hang up
 * Kept in the browser; the other open pages follow at once. ASCII only.
 *
 *   CallMode.get() -> 'walkie' | 'phone'            CallMode.configure(settings)    // default of the server (latchMode)
 *   CallMode.onChange(function (here) {...})        // here = changed on this page
 *   CallMode.bind(el, { t: t, text: true })         // draws the switch in el; text = name and hint of the active mode
 *   CallMode.duration(ms) -> '1:05'                 CallMode.ICON.walkie | phone | hangup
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
  read();
  window.addEventListener('storage', function (e) { if (e.key === KEY || e.key === null) { var was = get(); read(); if (get() !== was) changed(false); } });

  window.CallMode = {
    get: get, set: set, bind: bind, ICON: ICON,
    configure: function (s) { fallback = s && s.latchMode ? 'phone' : 'walkie'; changed(false); },
    onChange: function (fn) { listeners.push(fn); },
    duration: function (ms) { var s = Math.max(0, Math.floor(ms / 1000)); return Math.floor(s / 60) + ':' + ('0' + s % 60).slice(-2); }
  };
})();
