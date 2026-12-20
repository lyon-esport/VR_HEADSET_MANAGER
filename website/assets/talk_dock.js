/* Talk dock of the Video Monitor: the Talk page (vrhm_talk.html?dock=1) in a panel on the right of the
 * video grid, opened and hidden with the arrow tab (|> hides, <| shows). Shown only when Talk is enabled
 * (GET /api/voice/config, PTT.enabled). The panel is loaded the first time it is opened. When hidden, the
 * slim tab shows the team, the time and a live dot of the call of this browser, heard on the
 * BroadcastChannel 'vrhm-call' (call_mode.js link). The headsets of that call get a green frame and an
 * "in call" tag on their tiles (cells .cell[data-id]).
 * Open / hidden is kept per browser (localStorage vrhm-talk-dock). On a narrow screen (under 700 px, a phone) there
 * is no room beside the captures: no dock at all (its Talk page is unloaded), the top bar Talk button opens the Talk
 * page. ASCII only.
 */
(function () {
  'use strict';
  var KEY = 'vrhm-talk-dock', WIDTH = 390, NARROW = '(max-width: 699px)';
  var open = false, loaded = false, call = null, peers = {}, src = '';
  var root, panel, tab, frame, tabTxt, tabDot;

  function lsGet(k) { try { return localStorage.getItem(k); } catch (e) { return null; } }
  function lsSet(k, v) { try { localStorage.setItem(k, v); } catch (e) {} }
  var fr = /^fr/i.test(navigator.language || '');
  function tx(en, frText) { return fr ? frText : en; }

  function css() {
    var s = document.createElement('style');
    s.textContent =
      '#talk-dock{position:fixed;top:var(--talk-dock-top,48px);right:0;bottom:0;z-index:300;display:flex;pointer-events:none}' +
      '#talk-dock .td-panel{width:' + WIDTH + 'px;height:100%;background:#181a1f;border-left:1px solid #333;pointer-events:auto;display:none;position:relative}' +
      '#talk-dock.open .td-panel{display:block}' +
      '#talk-dock iframe{width:100%;height:100%;border:0;display:block}' +
      '#talk-dock .td-tab{align-self:center;pointer-events:auto;display:flex;flex-direction:column;align-items:center;gap:6px;padding:10px 6px;' +
        'background:#242424;color:#e8e8e8;border:1px solid #3a3a3a;border-right:0;border-radius:10px 0 0 10px;cursor:pointer;font:700 12px system-ui,sans-serif;min-width:36px}' +
      '#talk-dock .td-tab:hover{background:#2e2e2e}' +
      '#talk-dock .td-arrow{font-size:16px;line-height:1}' +
      '#talk-dock .td-txt{writing-mode:vertical-rl;transform:rotate(180deg);max-height:220px;overflow:hidden;white-space:nowrap;font-variant-numeric:tabular-nums}' +
      '#talk-dock .td-dot{width:10px;height:10px;border-radius:50%;background:#22c55e;display:none;animation:tdp 1.4s infinite}' +
      '#talk-dock.live .td-dot{display:block}' +
      '#talk-dock.open .td-txt,#talk-dock.open .td-dot{display:none}' +
      '@keyframes tdp{50%{opacity:.35}}' +
      '@media (prefers-reduced-motion:reduce){#talk-dock .td-dot{animation:none}}' +
      'body.talk-dock-open{padding-right:' + WIDTH + 'px;box-sizing:border-box}' +
      '[data-theme=light] #talk-dock .td-panel{background:#fff;border-color:#d0d0d0}' +
      '[data-theme=light] #talk-dock .td-tab{background:#fff;color:#111;border-color:#d0d0d0}' +
      '.talk-incall{outline:3px solid #22c55e;outline-offset:-3px}' +
      '.talk-incall-tag{position:absolute;left:8px;bottom:8px;z-index:20;background:#16a34a;color:#fff;font:800 11px system-ui,sans-serif;' +
        'text-transform:uppercase;letter-spacing:.05em;padding:3px 8px;border-radius:999px;pointer-events:none}' +
      '.talk-incall-tag.muted{background:#dc2626}' +
      'body.hidetopbar #talk-dock{top:0}';
    document.head.appendChild(s);
  }

  function fmt(ms) {
    var s = Math.max(0, Math.floor(ms / 1000)), m = Math.floor(s / 60);
    return m + ':' + ('0' + (s % 60)).slice(-2);
  }

  function setOpen(v, save) {
    open = !!v && !narrow();
    if (open && !loaded) { frame.src = src; loaded = true; }
    root.classList.toggle('open', open);
    document.body.classList.toggle('talk-dock-open', open);
    tab.title = open ? tx('Hide Talk', 'Masquer Talk') : tx('Show Talk', 'Afficher Talk');
    tab.querySelector('.td-arrow').textContent = open ? '\u203A|' : '|\u2039';
    if (save) lsSet(KEY, open ? '1' : '0');
    try { window.dispatchEvent(new Event('resize')); } catch (e) {}
  }

  function paintTab() {
    var now = Date.now(), best = null;
    Object.keys(peers).forEach(function (k) {
      if (now - peers[k].seen > 6000) { delete peers[k]; return; }
      if (!best || (peers[k].at || 0) > (best.at || 0)) best = peers[k];
    });
    call = best;
    root.classList.toggle('live', !!call);
    tabTxt.textContent = call ? ((call.place || 'Talk') + ' - ' + fmt(now - (call.at || now))) : 'Talk';
    tabDot.style.background = call && call.color ? call.color : '';
    markTiles();
  }

  // Green frame + "in call" / "muted" tag on the tiles of the headsets of the call.
  function markTiles() {
    var ids = {};
    if (call && call.ids) call.ids.forEach(function (id) { ids[String(id)] = true; });
    var cells = document.querySelectorAll('.cell[data-id]');
    for (var i = 0; i < cells.length; i++) {
      var on = !!ids[cells[i].getAttribute('data-id')];
      cells[i].classList.toggle('talk-incall', on);
      var tag = cells[i].querySelector(':scope > .talk-incall-tag');
      if (on && !tag) { tag = document.createElement('span'); tag.className = 'talk-incall-tag'; cells[i].appendChild(tag); }
      if (!on && tag) tag.parentNode.removeChild(tag);
      if (on) {
        var muted = !!(call && call.muted);
        tag.classList.toggle('muted', muted);
        tag.textContent = muted ? tx('muted', 'muet') : tx('in call', 'en appel');
      }
    }
  }

  function listen() {
    var ch = null;
    try { ch = new BroadcastChannel('vrhm-call'); } catch (e) { ch = null; }
    if (!ch) return;
    ch.onmessage = function (e) {
      var m = e.data || {};
      if (!m.from) return;
      if (m.kind === 'state') {
        if (m.joined) peers[m.from] = { place: m.joined.place, at: m.joined.at, color: m.joined.color, ids: m.joined.ids || [], muted: !!m.joined.muted, seen: Date.now() };
        else delete peers[m.from];
        paintTab();
      } else if (m.kind === 'gone') { delete peers[m.from]; paintTab(); }
    };
    try { ch.postMessage({ kind: 'hello', from: 'dock' + Math.random().toString(36).slice(2, 8), op: '' }); } catch (e) {}
    setInterval(paintTab, 1000);
  }

  function narrow() { return !!(window.matchMedia && window.matchMedia(NARROW).matches); }
  // Narrow: the dock goes away and its Talk page with it (no hidden page keeping a call); wide again: as stored.
  function applyNarrow() {
    var n = narrow();
    root.style.display = n ? 'none' : '';   // the dock CSS sets display: hidden would not hide it
    if (n) { if (loaded) { frame.src = 'about:blank'; loaded = false; } setOpen(false, false); }
    else setOpen(lsGet(KEY) === '1', false);
  }

  function build(cfg) {
    // The microphone needs a secure context: this page itself (localhost / HTTPS), else the HTTPS Talk front.
    var secure = window.isSecureContext;
    var https = cfg.https && cfg.https.enabled && cfg.https.port;
    src = secure || !https ? '/vrhm_talk.html?dock=1' : 'https://' + location.hostname + ':' + cfg.https.port + '/vrhm_talk.html?dock=1';
    css();
    root = document.createElement('div');
    root.id = 'talk-dock';
    root.innerHTML = '<button type="button" class="td-tab"><span class="td-arrow"></span><span class="td-dot"></span><span class="td-txt">Talk</span></button>' +
      '<div class="td-panel"><iframe title="Talk" allow="microphone; autoplay"></iframe></div>';
    document.body.appendChild(root);
    panel = root.querySelector('.td-panel'); tab = root.querySelector('.td-tab'); frame = root.querySelector('iframe');
    tabTxt = root.querySelector('.td-txt'); tabDot = root.querySelector('.td-dot');
    var bar = document.querySelector('.topbar');
    if (bar) document.documentElement.style.setProperty('--talk-dock-top', bar.getBoundingClientRect().height + 'px');
    tab.addEventListener('click', function () { setOpen(!open, true); });
    applyNarrow();
    if (window.matchMedia) { var mq = window.matchMedia(NARROW); if (mq.addEventListener) mq.addEventListener('change', applyNarrow); else if (mq.addListener) mq.addListener(applyNarrow); }
    listen();
  }

  function boot() {
    fetch('/api/voice/config', { cache: 'no-store' }).then(function (r) { return r.ok ? r.json() : null; }).then(function (c) {
      if (c && c.ok && c.settings && c.settings.enabled) build(c);
    }).catch(function () {});
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', boot);
  else boot();
})();
