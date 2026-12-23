/* Features turned off in the configuration (Kiosks, Talk, VQA, Applications) leave no menu or button on any page.
 * Mark an element with data-feature="kiosks|talk|vqa|apps": it is hidden while that feature is off, also when it is
 * added later (plain CSS on a class of <html>). Load it in <head>, before the elements are drawn.
 *
 *   VRHMFeatures.on('kiosks')    // false only when the server said it is off
 *   VRHMFeatures.refresh()       // ask the server again now (the configuration page, after a save); resolves to the states
 *   window 'vrhm-features'       // event sent when a state changed
 *
 * GET /api/features, asked again every 30 s while the page is visible. The last answer is kept in this browser, so a
 * page opens without flashing the hidden buttons. No answer (older server, offline): everything stays visible.
 * ASCII only.
 */
(function () {
  'use strict';
  var KEY = 'vrhm-features', NAMES = ['kiosks', 'talk', 'vqa', 'apps'], root = document.documentElement;
  var states = {};

  var st = document.createElement('style');
  st.textContent = NAMES.map(function (n) { return 'html.no-' + n + ' [data-feature~="' + n + '"]'; }).join(',') + '{display:none!important}';
  document.head.appendChild(st);

  function apply(f) {
    var changed = false;
    NAMES.forEach(function (n) {
      var on = f[n] !== false;
      if ((states[n] !== false) !== on) changed = true;
      states[n] = on;
      root.classList.toggle('no-' + n, !on);
    });
    if (changed) window.dispatchEvent(new Event('vrhm-features'));
  }
  function refresh() {
    return fetch('/api/features', { cache: 'no-store' }).then(function (r) { return r.ok ? r.json() : null; }).then(function (j) {
      if (!j || !j.ok || !j.features) return null;
      try { localStorage.setItem(KEY, JSON.stringify({ at: Date.now(), f: j.features })); } catch (e) {}
      apply(j.features);
      return j.features;
    }).catch(function () { return null; });
  }

  var last = null;
  try { last = JSON.parse(localStorage.getItem(KEY)); } catch (e) {}
  if (last && last.f) apply(last.f);
  // The video wall opens one overlay per headset: an answer a few seconds old is shared by all of them.
  if (last && Math.abs(Date.now() - last.at) < 5000) setTimeout(refresh, 3000 + Math.random() * 4000); else refresh();
  setInterval(function () { if (!document.hidden) refresh(); }, 30000);
  // A change made in another tab of this browser shows at once.
  window.addEventListener('storage', function (e) {
    if (e.key !== KEY || !e.newValue) return;
    try { apply(JSON.parse(e.newValue).f); } catch (err) {}
  });

  window.VRHMFeatures = { on: function (n) { return states[n] !== false; }, refresh: refresh };
})();
