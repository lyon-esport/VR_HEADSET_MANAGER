/* accessories.js - the one place that draws the haptic accessory chips.
 *
 * Accessories (bHaptics vest / sleeves, ProTube ProVolver...) come from the OpenHaptic
 * Bridge app on the headset. Every per-headset status object of the server carries
 *   accessories: [ { id, brand, type, name, ohbName, model, serial, connected, battery, zones }, ... ]
 * id is the device's hardware id (it can move between headsets); name is its friendly name
 * (from OHB, editable in VRHM on metric_history.html), ohbName the last name OHB reported.
 * and three views show them as a row of chips BELOW the headset:
 *   - headsets_monitoring.html   (name cell of the table)
 *   - template/headset_status.pshtml (the overlay, also shown inside the Video Monitor tiles)
 *   - video_monitor.html         (bottom-left badge of a streaming tile)
 *
 * A missing, null or empty `accessories` (older server, OHB not running, nothing paired)
 * renders nothing, so callers can pass the field as it comes.
 *
 * Colours follow the battery bands (same palette as MetricChart.levelColor): below the
 * critical level red, below the warning level orange, else green; grey and dimmed when
 * the device is disconnected or its battery is unknown.
 *
 * Public surface (window.Accessories):
 *   render(list, opts)   -> HTML string ('' when there is nothing to show)
 *   setThresholds(warn, crit) / loadThresholds()   (loadThresholds reads /api/config; always resolves)
 *   bindClicks()         one delegated click handler: a chip opens metric_history.html
 *   historyUrl(headsetId, accessory)
 *   icon(type)           -> inline SVG string of the type icon (settings dialog, Haptic devices tab)
 *   levelClass(a)        -> 'ok' | 'warn' | 'crit' | 'off' with the loaded thresholds (the .acc-chip colour classes)
 *
 * opts: { headsetId, warn, crit, link (default true: chips are buttons), variant ('overlay' = big,
 *         'icons' = one small battery-coloured icon per accessory, no text: headset list),
 *         connectedOnly (true: hide disconnected accessories) }
 */
(function () {
  'use strict';

  var thresholds = { warn: 50, crit: 20 };   // mirrors config_files_loader.ps1 defaults

  var COLOR = { ok: '#22c55e', warn: '#f97316', crit: '#ef4444', off: '#6b7280' };

  // 24x24 line icons, stroke = currentColor. One per accessory type of the OHB API.
  var ICONS = {
    gun:     '<path d="M3 7h17v4H10l-1 8H5l1-8H3z"/><path d="M10 11c0 2 1 3 3 3"/>',
    vest:    '<path d="M7 3 4 6v15h16V6l-3-3-2 3h-6z"/><path d="M12 6v15"/>',
    arm:     '<ellipse cx="12" cy="7" rx="8" ry="3"/><path d="M4 7v10c0 1.7 3.6 3 8 3s8-1.3 8-3V7"/><circle cx="8.5" cy="14" r="1"/><circle cx="12" cy="15" r="1"/><circle cx="15.5" cy="14" r="1"/>',
    head:    '<circle cx="12" cy="8" r="4"/><path d="M5 21a7 7 0 0 1 14 0"/>',
    hand:    '<path d="M8 12V5a1.5 1.5 0 0 1 3 0v6M11 11V3.5a1.5 1.5 0 0 1 3 0V11M14 11V5a1.5 1.5 0 0 1 3 0v8c0 5-2 8-6 8s-5-2-7-6l-1-2a1.5 1.5 0 0 1 3-1l2 2"/>',
    foot:    '<path d="M4 20h16"/><path d="M6 20V5h5v6l7 3v6"/>',
    unknown: '<circle cx="12" cy="12" r="9"/><path d="M9.5 9a2.5 2.5 0 1 1 3.5 2.3c-.7.4-1 .9-1 1.7M12 17h.01"/>'
  };

  function esc(v) {
    return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) {
      return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c];
    });
  }

  // Same aliases as ConvertTo-HeadsetAccessory (server), for data stored before they existed.
  var TYPE_ALIAS = { face: 'head', jacket: 'vest', glove: 'hand', forearm: 'arm' };

  function iconSvg(type) {
    var body = ICONS[TYPE_ALIAS[type] || type] || ICONS.unknown;
    return '<svg class="acc-ic" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" ' +
           'stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">' + body + '</svg>';
  }

  function setThresholds(warn, crit) {
    var w = parseFloat(warn), c = parseFloat(crit);
    if (!isNaN(w)) thresholds.warn = w;
    if (!isNaN(c)) thresholds.crit = c;
  }

  var thresholdsPromise = null;
  function loadThresholds() {
    if (!thresholdsPromise) {
      thresholdsPromise = fetch('/api/config')
        .then(function (r) { return r.json(); })
        .then(function (cfg) {
          var t = cfg && cfg.Monitoring && cfg.Monitoring.thresholds;
          if (t) setThresholds(t.accessories_battery_warningLevel, t.accessories_battery_criticalLevel);
        })
        .catch(function () {});
    }
    return thresholdsPromise;
  }

  function batteryOf(a) {
    var b = a.battery;
    if (b == null || b === '' || b === '-') return null;
    b = Number(b);
    return isNaN(b) ? null : b;
  }

  function levelClass(a, warn, crit) {
    var b = batteryOf(a);
    if (a.connected === false || b === null) return 'off';
    if (b < crit) return 'crit';
    if (b < warn) return 'warn';
    return 'ok';
  }

  function tooltip(a) {
    var lines = [a.name || a.id || 'Accessory'];
    // name is the friendly name of the device registry (editable on its history page).
    if (a.ohbName && a.ohbName !== a.name) lines.push('OHB name: ' + a.ohbName);
    if (a.model && a.model !== a.name) lines.push('Model: ' + a.model);
    if (a.serial) lines.push('Serial: ' + a.serial);
    var zones = Array.isArray(a.zones) ? a.zones.join(', ') : (a.zones || '');
    if (zones) lines.push('Zones: ' + zones);
    lines.push(a.connected === false ? 'Disconnected' : 'Connected');
    return lines.join('\n');
  }

  function historyUrl(headsetId, a) {
    return 'metric_history.html?id=' + encodeURIComponent(headsetId) +
           '&metric=' + encodeURIComponent('acc:' + a.id) + '&hours=1' +
           '&label=' + encodeURIComponent(a.name || a.id);
  }

  // Body order, as worn, left to right: left gun, left arm, left hand, left foot, head, vest, right foot,
  // right hand, right arm, right gun; unknown types last. Connected devices come first.
  var BODY_LEFT  = { gun: 0, arm: 1, hand: 2, foot: 3 };
  var BODY_RIGHT = { foot: 6, hand: 7, arm: 8, gun: 9 };
  var BODY_MID   = { head: 4, vest: 5 };

  // 'left' / 'right' from the OHB id, the zones or the name (e.g. 'bhaptics:arm.left', 'gun.right', 'Sleeve L').
  function sideOf(a) {
    var txt = [a.ohbId, a.id, (a.zones || []).join(' '), a.name, a.ohbName].join(' ').toLowerCase();
    if (/(^|[^a-z])(left|l)([^a-z]|$)/.test(txt.replace(/[.:_-]/g, ' '))) return 'left';
    if (/(^|[^a-z])(right|r)([^a-z]|$)/.test(txt.replace(/[.:_-]/g, ' '))) return 'right';
    return '';
  }

  function bodyRank(a) {
    var t = TYPE_ALIAS[a.type] || a.type;
    if (BODY_MID.hasOwnProperty(t)) return BODY_MID[t];
    var side = sideOf(a);
    if (side === 'left' && BODY_LEFT.hasOwnProperty(t)) return BODY_LEFT[t];
    if (side === 'right' && BODY_RIGHT.hasOwnProperty(t)) return BODY_RIGHT[t];
    if (BODY_RIGHT.hasOwnProperty(t)) return BODY_RIGHT[t];   // side unknown: right hand side, most guns are right
    return 10;
  }

  // A copy of the list sorted for display: connected first, then body order, then name.
  function sortBody(list) {
    if (!Array.isArray(list)) return [];
    return list.filter(function (a) { return a && a.id; }).slice().sort(function (x, y) {
      var cx = x.connected === false ? 1 : 0, cy = y.connected === false ? 1 : 0;
      if (cx !== cy) return cx - cy;
      var rx = bodyRank(x), ry = bodyRank(y);
      if (rx !== ry) return rx - ry;
      return String(x.name || x.id).localeCompare(String(y.name || y.id));
    });
  }

  function render(list, opts) {
    opts = opts || {};
    if (!Array.isArray(list) || !list.length) return '';
    list = sortBody(list);
    var warn = opts.warn != null ? opts.warn : thresholds.warn;
    var crit = opts.crit != null ? opts.crit : thresholds.crit;
    var hid  = parseInt(opts.headsetId, 10) || 0;
    var link = opts.link !== false && hid > 0;

    var chips = list.map(function (a) {
      if (!a || !a.id) return '';
      if (opts.connectedOnly && a.connected === false) return '';
      var lvl = levelClass(a, warn, crit);
      var b   = batteryOf(a);
      var txt = b === null ? '-' : (Math.round(b) + ' %');
      var tip = esc(tooltip(a));
      var inner = iconSvg(a.type) + (opts.variant === 'icons' ? '' : '<span class="acc-val">' + esc(txt) + '</span>');
      if (opts.variant === 'icons') tip = esc(tooltip(a) + '\nBattery: ' + txt);
      var cls = 'acc-chip acc-' + lvl;
      var aria = esc((a.name || a.id) + ' battery ' + txt);
      if (!link) return '<span class="' + cls + '" title="' + tip + '" aria-label="' + aria + '">' + inner + '</span>';
      return '<button type="button" class="' + cls + '" title="' + tip + '" aria-label="' + aria + '" ' +
             'data-acc-url="' + esc(historyUrl(hid, a)) + '">' + inner + '</button>';
    }).join('');
    if (!chips) return '';
    var rowCls = opts.variant === 'overlay' ? ' acc-row-overlay' : (opts.variant === 'icons' ? ' acc-row-icons' : '');
    return '<div class="acc-row' + rowCls + '">' + chips + '</div>';
  }

  // Delegated, so it survives the tables / tiles being re-rendered on every poll.
  var bound = false;
  function bindClicks() {
    if (bound) return;
    bound = true;
    document.addEventListener('click', function (e) {
      var chip = e.target.closest && e.target.closest('.acc-chip[data-acc-url]');
      if (chip) window.location.href = chip.getAttribute('data-acc-url');
    });
  }

  // Styles live here with the markup, so a page only has to load this one file.
  var css =
    '.acc-row{display:flex;flex-wrap:wrap;gap:4px;align-items:center;font-size:12px;line-height:1.2}' +
    '.acc-chip{display:inline-flex;align-items:center;gap:4px;padding:2px 7px;border-radius:999px;' +
      'border:1px solid currentColor;background:rgba(255,255,255,0.05);font:inherit;font-variant-numeric:tabular-nums;' +
      'white-space:nowrap;cursor:default;color:#22c55e}' +
    'button.acc-chip{cursor:pointer}' +
    'button.acc-chip:hover{background:rgba(59,130,246,0.15)}' +
    '.acc-ic{width:1.15em;height:1.15em;flex:none}' +
    '.acc-chip.acc-ok{color:' + COLOR.ok + '}' +
    '.acc-chip.acc-warn{color:' + COLOR.warn + '}' +
    '.acc-chip.acc-crit{color:' + COLOR.crit + '}' +
    '.acc-chip.acc-off{color:' + COLOR.off + ';opacity:.6}' +
    '[data-theme="light"] .acc-chip{background:rgba(0,0,0,0.05)}' +
    // Overlay (OBS / Video Monitor iframe): same scale as the battery pill next to it.
    '.acc-row-overlay{justify-content:center;gap:10px;font-size:clamp(22px,4vw,30px);margin-top:16px;' +
      'text-shadow:0 2px 6px rgba(0,0,0,0.35)}' +
    '.acc-row-overlay .acc-chip{padding:6px 14px;gap:8px}' +
    // Icons only (headset list): small, borderless, coloured by battery level; battery in the tooltip.
    '.acc-row-icons{justify-content:center;gap:3px;margin-top:3px;font-size:13px}' +
    '.acc-row-icons .acc-chip,[data-theme="light"] .acc-row-icons .acc-chip{border:0;background:none;padding:1px;border-radius:4px}';
  var style = document.createElement('style');
  style.textContent = css;
  (document.head || document.documentElement).appendChild(style);

  window.Accessories = {
    render: render,
    setThresholds: setThresholds,
    loadThresholds: loadThresholds,
    bindClicks: bindClicks,
    historyUrl: historyUrl,
    icon: iconSvg,
    sortBody: sortBody,
    levelClass: function (a) { return levelClass(a || {}, thresholds.warn, thresholds.crit); }
  };
})();
