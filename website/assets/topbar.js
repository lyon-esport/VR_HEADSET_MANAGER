/* VR Headset Manager - Shared Topbar
 * Provides shared brand HTML, Config dropdown HTML, and dropdown JS behaviour.
 * Include in <head> before the page's own scripts.
 * Usage in <header class="topbar">:
 *   <script>document.write(TopBar.brandHTML)</script>
 *   ... (page-specific center section) ...
 *   <div class="topbar-right">
 *     ... (page-specific buttons) ...
 *     <script>document.write(TopBar.configMenuHTML)</script>
 *   </div>
 */
(function () {
  // Apply saved theme immediately to avoid flash of wrong theme
  try { if (localStorage.getItem('vrm-theme') === 'light') document.documentElement.setAttribute('data-theme', 'light'); } catch (e) {}

  // Inject shared styles: responsive topbar rule + shutdown-all modal.
  (function () {
    var s = document.createElement('style');
    s.textContent = [
      '@media (max-width:700px){#topbar-vqa-warning-label{display:none!important}}',
      '.shutdown-all-modal{position:fixed;inset:0;z-index:9999;background:rgba(0,0,0,.72);display:flex;align-items:center;justify-content:center}',
      '.shutdown-all-modal__box{background:#1a1a1a;border:1px solid #333;border-radius:10px;min-width:300px;max-width:380px;width:90%;padding:24px 26px;display:flex;flex-direction:column;gap:14px;box-shadow:0 8px 32px rgba(0,0,0,.6)}',
      '.shutdown-all-modal__title{display:flex;align-items:center;gap:10px;font-size:14px;font-weight:700;color:#ef4444}',
      '.shutdown-all-modal__sub{font-size:12px;color:#9ca3af;line-height:1.5}',
      '.shutdown-all-modal__sub strong{color:#e0e0e0}',
      '.shutdown-all-modal__list{display:flex;flex-direction:column;gap:5px;max-height:160px;overflow-y:auto;padding:8px 10px;border-radius:6px;background:rgba(239,68,68,.07);border:1px solid rgba(239,68,68,.2)}',
      '.shutdown-all-modal__list-item{display:flex;align-items:center;gap:7px;font-size:12px;color:#e0e0e0;padding:4px 6px;border-radius:5px;cursor:pointer;user-select:none}',
      '.shutdown-all-modal__list-item:hover{background:rgba(239,68,68,.1)}',
      '.shutdown-all-modal__list-item input[type=checkbox]{accent-color:#ef4444;width:13px;height:13px;cursor:pointer;flex-shrink:0}',
      '.shutdown-all-modal__list-item svg{flex-shrink:0;color:#ef4444}',
      '.shutdown-all-modal__empty{font-size:12px;color:#9ca3af;text-align:center;padding:4px 0}',
      '.shutdown-all-modal__app-row{display:flex;align-items:center;gap:9px;padding:9px 11px;border-radius:7px;background:#111;border:1px solid #2a2a2a;cursor:pointer;user-select:none}',
      '.shutdown-all-modal__app-row input[type=checkbox]{accent-color:#ef4444;width:14px;height:14px;cursor:pointer;flex-shrink:0}',
      '.shutdown-all-modal__app-row span{font-size:12px;color:#9ca3af}',
      '.shutdown-all-modal__confirm-row{font-size:12px;color:#9ca3af}',
      '.shutdown-all-modal__confirm-row strong{color:#e5e7eb}',
      '.shutdown-all-modal__input{display:block;margin-top:8px;background:#111;border:1px solid #444;border-radius:6px;color:#e0e0e0;font-size:13px;padding:7px 10px;width:100%;box-sizing:border-box;letter-spacing:2px;outline:none}',
      '.shutdown-all-modal__input:focus{border-color:#ef4444}',
      '.shutdown-all-modal__actions{display:flex;justify-content:flex-end;gap:8px}',
      '.shutdown-all-modal__status{font-size:12px;color:#9ca3af;text-align:center}',
      '.vrhm-sd-btn{padding:7px 16px;border-radius:6px;border:1px solid #333;background:transparent;color:#9ca3af;font-size:13px;font-weight:600;cursor:pointer;transition:background .12s,color .12s,border-color .12s}',
      '.vrhm-sd-btn:hover{color:#ccc;border-color:#444}',
      '.vrhm-sd-btn.danger{border-color:rgba(239,68,68,.4);background:rgba(239,68,68,.15);color:#ef4444}',
      '.vrhm-sd-btn.danger:hover{background:rgba(239,68,68,.25)}',
      '.vrhm-sd-btn:disabled{opacity:.35;cursor:not-allowed;pointer-events:none}',
      '.shutdown-all-modal__host-row{display:flex;align-items:center;gap:9px;padding:9px 11px;border-radius:7px;background:rgba(239,68,68,.1);border:1px solid rgba(239,68,68,.35);cursor:pointer;user-select:none}',
      '.shutdown-all-modal__host-row input[type=checkbox]{accent-color:#ef4444;width:14px;height:14px;cursor:pointer;flex-shrink:0}',
      '.shutdown-all-modal__host-row svg{flex-shrink:0;color:#ef4444}',
      '.shutdown-all-modal__host-row span{font-size:12px;color:#ef4444;font-weight:600}',
      '.shutdown-all-modal__host-row.is-disabled{opacity:.5;pointer-events:none}',
      '.shutdown-all-modal__app-row.is-disabled{opacity:.5;pointer-events:none}',
      '.shutdown-all-modal__app-row-note{font-size:11px;color:#ef4444;margin-top:-6px}',
      '.shutdown-all-modal__kiosk-row span{min-width:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}',
      '.shutdown-all-modal__kiosk-row svg{flex-shrink:0;color:#ef4444}',
      '.host-warn-modal{position:fixed;inset:0;z-index:10000;background:rgba(0,0,0,.8);display:flex;align-items:center;justify-content:center}',
      '.host-warn-modal__box{background:#1a1a1a;border:1px solid rgba(239,68,68,.5);border-radius:10px;min-width:300px;max-width:420px;width:90%;padding:26px;display:flex;flex-direction:column;align-items:center;gap:12px;box-shadow:0 8px 40px rgba(0,0,0,.7)}',
      '.host-warn-modal__icon{color:#ef4444}',
      '.host-warn-modal__title{font-size:15px;font-weight:700;color:#ef4444;text-align:center}',
      '.host-warn-modal__text{font-size:12.5px;color:#c7c7c7;line-height:1.6;text-align:center}',
      '.host-warn-modal__text strong{color:#e5e7eb}',
      '.host-warn-modal__actions{display:flex;flex-direction:column;gap:8px;width:100%;margin-top:6px}',
      '.host-warn-modal__actions .vrhm-sd-btn{width:100%}',
      '[data-theme=light] .shutdown-all-modal__box{background:#fff;border-color:#e0e0e0;box-shadow:0 8px 32px rgba(0,0,0,.12)}',
      '[data-theme=light] .shutdown-all-modal__sub{color:#6b7280}',
      '[data-theme=light] .shutdown-all-modal__sub strong{color:#111}',
      '[data-theme=light] .shutdown-all-modal__list{background:rgba(239,68,68,.05)}',
      '[data-theme=light] .shutdown-all-modal__list-item{color:#111}',
      '[data-theme=light] .shutdown-all-modal__app-row{background:#f9fafb;border-color:#e5e7eb}',
      '[data-theme=light] .shutdown-all-modal__app-row span{color:#374151}',
      '[data-theme=light] .shutdown-all-modal__host-row{background:rgba(239,68,68,.07)}',
      '[data-theme=light] .shutdown-all-modal__confirm-row{color:#374151}',
      '[data-theme=light] .shutdown-all-modal__confirm-row strong{color:#111}',
      '[data-theme=light] .shutdown-all-modal__input{background:#f5f5f5;border-color:#ccc;color:#111}',
      '[data-theme=light] .vrhm-sd-btn{background:#e8e8e8;border-color:#ccc;color:#444}',
      '[data-theme=light] .vrhm-sd-btn:hover{background:#ddd;border-color:#aaa;color:#111}',
      '[data-theme=light] .host-warn-modal__box{background:#fff;border-color:rgba(239,68,68,.4);box-shadow:0 8px 40px rgba(0,0,0,.18)}',
      '[data-theme=light] .host-warn-modal__text{color:#374151}',
      '[data-theme=light] .host-warn-modal__text strong{color:#111}',
    ].join('');
    document.head.appendChild(s);
  }());

  var _filterCallback = null;

  var BRAND_SVG =
    '<svg width="16" height="16" viewBox="0 0 24 24" fill="none"' +
    ' stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">' +
    '<path d="M2 12s3-7 10-7 10 7 10 7-3 7-10 7-10-7-10-7Z"/>' +
    '<circle cx="12" cy="12" r="3"/>' +
    '</svg>';

  var CHEVRON_SVG =
    '<svg class="chevron" width="12" height="12" viewBox="0 0 24 24" fill="none"' +
    ' stroke="currentColor" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round">' +
    '<polyline points="6 9 12 15 18 9"/></svg>';

  var CHECK_SVG =
    '<svg class="item-check" width="12" height="12" viewBox="0 0 24 24" fill="none"' +
    ' stroke="currentColor" stroke-width="3" stroke-linecap="round" stroke-linejoin="round">' +
    '<polyline points="20 6 9 17 4 12"/></svg>';

  window.TopBar = {
    // Brand + a hidden VQA warning icon to its right. The icon is shown by
    // TopBar.initVqaWarning() when VQA detects a mitigation condition and VQO
    // auto-apply is off. Click navigates to the Video Quality Automation page.
    brandHTML:
      '<a href="/" class="topbar-brand">' +
        BRAND_SVG +
        '<span class="topbar-btn-label">VR Headset Manager</span>' +
      '</a>' +
      '<a href="/headsets_monitoring.html#vqa-section" id="topbar-vqa-warning" data-feature="vqa" ' +
         'title="Video quality mitigation needed" ' +
         'style="display:none;align-items:center;gap:6px;padding:4px 10px;margin-left:8px;' +
         'border-radius:6px;text-decoration:none;font-size:11px;font-weight:700;letter-spacing:0.04em;' +
         'background:rgba(250,204,21,0.18);color:#b45309;border:1px solid rgba(250,204,21,0.55);' +
         'transition:background 0.15s,color 0.15s,border-color 0.15s">' +
        '<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" ' +
             'stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round">' +
          '<path d="M10.29 3.86 1.82 18a2 2 0 0 0 1.71 3h16.94a2 2 0 0 0 1.71-3L13.71 3.86a2 2 0 0 0-3.42 0z"/>' +
          '<line x1="12" y1="9" x2="12" y2="13"/><line x1="12" y1="17" x2="12.01" y2="17"/>' +
        '</svg>' +
        '<span id="topbar-vqa-warning-label">MITIGATION RECOMMENDED</span>' +
      '</a>',

    vsepHTML: '<div class="v-sep"></div>',

    // Compact filter dropdown shell — always visible
    compactDropdownHTML:
      '<div class="headset-filter-compact" id="headset-filter-compact">' +
        '<button class="headset-filter-compact-btn" id="headset-filter-compact-toggle" title="Filters">' +
          '<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">' +
            '<rect x="2" y="3" width="20" height="14" rx="2"/><polyline points="8 21 12 17 16 21"/>' +
          '</svg>' +
          '<span class="topbar-btn-label">Filters</span>' +
          CHEVRON_SVG +
        '</button>' +
        '<div class="headset-filter-compact-panel" id="headset-filter-compact-panel"></div>' +
      '</div>',

    // Shared preset filter buttons — inject into .topbar-filters with document.write
    // IDs: filter-all, filter-online, filter-scrcpy, filter-offline
    // Wire actions with TopBar.initFilters(callback) or TopBar.setActiveFilter(id)
    filtersHTML:
      '<button class="filter-btn active" id="filter-all">' +
        '<span class="dot" style="background:#666"></span><span class="topbar-btn-label">All</span>' +
      '</button>' +
      '<button class="filter-btn" id="filter-online">' +
        '<span class="dot" style="background:#22c55e"></span><span class="topbar-btn-label">Online</span>' +
      '</button>' +
      '<button class="filter-btn" id="filter-scrcpy">' +
        '<span class="dot" style="background:#3b82f6"></span><span class="topbar-btn-label">Scrcpy</span>' +
      '</button>' +
      '<button class="filter-btn" id="filter-offline">' +
        '<span class="dot" style="background:#ef4444"></span><span class="topbar-btn-label">Offline</span>' +
      '</button>',

    // Wire the 4 preset filter buttons. onFilter(id) is called with the selected filter id.
    initFilters: function (onFilter) {
      _filterCallback = onFilter;
      var ids = ['all', 'online', 'scrcpy', 'offline'];
      document.addEventListener('DOMContentLoaded', function () {
        ids.forEach(function (id) {
          var btn = document.getElementById('filter-' + id);
          if (!btn) return;
          btn.addEventListener('click', function () {
            TopBar.triggerFilter(id);
          });
        });
      });
    },

    // Trigger a filter — updates active state AND calls the page callback
    triggerFilter: function (id) {
      TopBar.setActiveFilter(id);
      if (_filterCallback) _filterCallback(id);
    },

    // Set one preset button active, deactivate the others (pill buttons + compact items)
    setActiveFilter: function (id) {
      ['all', 'online', 'scrcpy', 'offline'].forEach(function (b) {
        var el = document.getElementById('filter-' + b);
        if (el) el.classList.toggle('active', b === id);
        var cel = document.getElementById('compact-filter-' + b);
        if (cel) cel.classList.toggle('checked', b === id);
      });
    },

    // Deactivate all preset buttons
    clearPresetFilters: function () {
      ['all', 'online', 'scrcpy', 'offline'].forEach(function (b) {
        var el = document.getElementById('filter-' + b);
        if (el) el.classList.remove('active');
      });
    },

    // Wire compact filter dropdown: open/close and preset items with colored dots.
    // Call once at boot. For per-headset items call addCompactDivider/addCompactItem after.
    initCompact: function () {
      document.addEventListener('DOMContentLoaded', function () {
        var toggle = document.getElementById('headset-filter-compact-toggle');
        var panel  = document.getElementById('headset-filter-compact-panel');
        if (!toggle || !panel) return;

        // Populate preset section with colored dots
        var LABELS = { all: 'All', online: 'Online', scrcpy: 'Scrcpy', offline: 'Offline' };
        var DOTS   = { all: '#666', online: '#22c55e', scrcpy: '#3b82f6', offline: '#ef4444' };
        ['all', 'online', 'scrcpy', 'offline'].forEach(function (id) {
          var item = document.createElement('button');
          item.className = 'headset-filter-compact-item' + (id === 'all' ? ' checked' : '');
          item.id = 'compact-filter-' + id;
          item.innerHTML =
            CHECK_SVG +
            '<span style="width:8px;height:8px;border-radius:50%;background:' + DOTS[id] + ';flex-shrink:0;display:inline-block"></span>' +
            LABELS[id];
          item.addEventListener('click', function () {
            TopBar.triggerFilter(id);
            panel.classList.remove('open');
            toggle.classList.remove('open');
          });
          panel.appendChild(item);
        });

        // Toggle open / close
        toggle.addEventListener('click', function (e) {
          e.stopPropagation();
          var open = panel.classList.toggle('open');
          toggle.classList.toggle('open', open);
        });
        document.addEventListener('click', function () {
          panel.classList.remove('open');
          toggle.classList.remove('open');
        });
      });
    },

    // Add a divider to the compact panel
    addCompactDivider: function () {
      var panel = document.getElementById('headset-filter-compact-panel');
      if (!panel) return;
      var div = document.createElement('div');
      div.className = 'headset-filter-compact-divider';
      panel.appendChild(div);
    },

    // Add a per-headset entry to the compact panel
    addCompactItem: function (label, dn, checked, onClick) {
      var panel = document.getElementById('headset-filter-compact-panel');
      if (!panel) return;
      var item = document.createElement('button');
      item.className = 'headset-filter-compact-item' + (checked ? ' checked' : '');
      item.dataset.compactHeadset = dn;
      item.innerHTML = CHECK_SVG + label;
      item.addEventListener('click', onClick);
      panel.appendChild(item);
    },

    // Update a per-headset compact entry's checked state
    setCompactItemChecked: function (dn, checked) {
      var item = document.querySelector('[data-compact-headset="' + dn + '"]');
      if (item) item.classList.toggle('checked', checked);
    },

    // Talk button, left of Monitoring. Hidden until GET /api/voice/config says the Talk
    // feature (PTT.enabled) is on (initTalkButton). It opens talk_trust.html, which jumps to
    // the HTTPS Talk page as soon as this browser trusts the certificate (ADR-0052).
    monitoringBtnHTML:
      '<a class="topbar-btn" href="/talk_trust.html" id="topbar-talk-btn" data-feature="talk" title="Talk" style="display:none">' +
        '<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">' +
          '<line x1="9" y1="8" x2="9" y2="2"/><line x1="15" y1="8" x2="15" y2="5"/><rect x="6" y="8" width="12" height="14" rx="2"/><rect x="9" y="11" width="6" height="3"/><line x1="9.5" y1="17" x2="14.5" y2="17"/><line x1="9.5" y1="19.5" x2="14.5" y2="19.5"/>' +
        '</svg>' +
        '<span class="topbar-btn-label">Talk</span>' +
      '</a>' +
      '<a class="topbar-btn" href="/headsets_monitoring.html" id="headsets-monitoring-btn" title="Headsets Monitoring">' +
        '<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">' +
          '<rect x="3" y="3" width="18" height="18" rx="2"/><line x1="3" y1="9" x2="21" y2="9"/><line x1="3" y1="15" x2="21" y2="15"/><line x1="9" y1="9" x2="9" y2="21"/>' +
        '</svg>' +
        '<span class="topbar-btn-label">Monitoring</span>' +
      '</a>',

    manageDevicesBtnHTML:
      '<div class="headset-menu" id="headset-menu">' +
        '<a class="topbar-btn headset-menu-btn" href="/headsets_settings.html" id="headset-settings-btn" title="Headset Settings">' +
          '<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">' +
            '<line x1="4" y1="21" x2="4" y2="14"/><line x1="4" y1="10" x2="4" y2="3"/>' +
            '<line x1="12" y1="21" x2="12" y2="12"/><line x1="12" y1="8" x2="12" y2="3"/>' +
            '<line x1="20" y1="21" x2="20" y2="16"/><line x1="20" y1="12" x2="20" y2="3"/>' +
            '<line x1="1" y1="14" x2="7" y2="14"/><line x1="9" y1="8" x2="15" y2="8"/><line x1="17" y1="16" x2="23" y2="16"/>' +
          '</svg>' +
          '<span class="topbar-btn-label">Headset Settings</span>' +
          CHEVRON_SVG +
        '</a>' +
        '<div class="headset-menu-dropdown" id="headset-menu-dropdown">' +

          '<div class="drop-section">' +
            '<a class="drop-item" href="/headsets_settings.html">' +
              '<svg class="drop-item-icon" width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">' +
                '<line x1="4" y1="21" x2="4" y2="14"/><line x1="4" y1="10" x2="4" y2="3"/>' +
                '<line x1="12" y1="21" x2="12" y2="12"/><line x1="12" y1="8" x2="12" y2="3"/>' +
                '<line x1="20" y1="21" x2="20" y2="16"/><line x1="20" y1="12" x2="20" y2="3"/>' +
                '<line x1="1" y1="14" x2="7" y2="14"/><line x1="9" y1="8" x2="15" y2="8"/><line x1="17" y1="16" x2="23" y2="16"/>' +
              '</svg>' +
              'Headset Settings' +
            '</a>' +
            '<a class="drop-item" href="/headsets_settings.html#manage">' +
              '<svg class="drop-item-icon" width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">' +
                '<line x1="12" y1="5" x2="12" y2="19"/><line x1="5" y1="12" x2="19" y2="12"/>' +
              '</svg>' +
              'Add New Headset' +
            '</a>' +
            '<a class="drop-item" href="/vrhm_config.html">' +
              '<svg class="drop-item-icon" width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">' +
                '<polygon points="12 2 2 7 12 12 22 7 12 2"/>' +
                '<polyline points="2 17 12 22 22 17"/>' +
                '<polyline points="2 12 12 17 22 12"/>' +
              '</svg>' +
              'Manage Scrcpy Capture Profiles' +
            '</a>' +
          '</div>' +

          '<div class="drop-section">' +
            '<div class="drop-section-label">Quick Actions</div>' +
            '<button class="drop-item" id="hs-start-all-btn">' +
              '<svg class="drop-item-icon" width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">' +
                '<polygon points="5 3 19 12 5 21 5 3"/>' +
              '</svg>' +
              'Start Scrcpy for All Headsets' +
            '</button>' +
            '<button class="drop-item" id="hs-stop-all-btn">' +
              '<svg class="drop-item-icon" width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">' +
                '<rect x="3" y="3" width="18" height="18" rx="2" ry="2"/>' +
              '</svg>' +
              'Stop Scrcpy for All Headsets' +
            '</button>' +
            '<button class="drop-item drop-item-danger" id="hs-shutdown-all-btn">' +
              '<svg class="drop-item-icon" width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">' +
                '<path d="M18.36 6.64a9 9 0 1 1-12.73 0"/>' +
                '<line x1="12" y1="2" x2="12" y2="12"/>' +
              '</svg>' +
              'Shutdown All Headsets' +
            '</button>' +
          '</div>' +

        '</div>' +
      '</div>',

    // Wire the Headset Settings button (kept for backward compatibility).
    // If onOpen is provided it is called on click; otherwise navigates to /headsets_settings.html.
    initManageDevicesBtn: function (onOpen) {
      document.addEventListener('DOMContentLoaded', function () {
        var btn = document.getElementById('headset-settings-btn');
        if (!btn) return;
        if (typeof onOpen === 'function') {
          btn.addEventListener('click', function (e) { e.preventDefault(); onOpen(); });
        }
      });
    },

    configMenuHTML:
      '<div class="actions-menu" id="actions-menu">' +
        '<button class="actions-btn" id="actions-toggle" title="Config">' +
          '<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">' +
            '<line x1="3" y1="6" x2="21" y2="6"/><line x1="3" y1="12" x2="21" y2="12"/><line x1="3" y1="18" x2="21" y2="18"/>' +
          '</svg>' +
          '<span class="topbar-btn-label">Config</span>' +
          CHEVRON_SVG +
        '</button>' +
        '<div class="actions-dropdown" id="actions-dropdown">' +

          '<div class="drop-section">' +
            '<div class="drop-section-label">Navigate</div>' +
            '<a class="drop-item" href="/">' +
              '<svg class="drop-item-icon" width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">' +
                '<polygon points="23 7 16 12 23 17 23 7"/><rect x="1" y="5" width="15" height="14" rx="2" ry="2"/>' +
              '</svg>' +
              'Video Monitor' +
            '</a>' +
            '<a class="drop-item" href="/headsets_monitoring.html">' +
              '<svg class="drop-item-icon" width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">' +
                '<rect x="3" y="3" width="18" height="18" rx="2"/><line x1="3" y1="9" x2="21" y2="9"/><line x1="3" y1="15" x2="21" y2="15"/><line x1="9" y1="9" x2="9" y2="21"/>' +
              '</svg>' +
              'Headsets Monitoring' +
            '</a>' +
            '<a class="drop-item" href="/headsets_settings.html">' +
              '<svg class="drop-item-icon" width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">' +
                '<line x1="4" y1="21" x2="4" y2="14"/><line x1="4" y1="10" x2="4" y2="3"/>' +
                '<line x1="12" y1="21" x2="12" y2="12"/><line x1="12" y1="8" x2="12" y2="3"/>' +
                '<line x1="20" y1="21" x2="20" y2="16"/><line x1="20" y1="12" x2="20" y2="3"/>' +
                '<line x1="1" y1="14" x2="7" y2="14"/><line x1="9" y1="8" x2="15" y2="8"/><line x1="17" y1="16" x2="23" y2="16"/>' +
              '</svg>' +
              'Headset Settings' +
            '</a>' +
            '<a class="drop-item" href="/kiosk_screens.html" data-feature="kiosks">' +
              '<svg class="drop-item-icon" width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">' +
                '<rect x="2" y="3" width="20" height="14" rx="2"/><line x1="8" y1="21" x2="16" y2="21"/><line x1="12" y1="17" x2="12" y2="21"/>' +
              '</svg>' +
              'Kiosk Screens' +
            '</a>' +
            '<a class="drop-item" href="/recordings.html">' +
              '<svg class="drop-item-icon" width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">' +
                '<rect x="2" y="4" width="20" height="16" rx="2"/><line x1="7" y1="4" x2="7" y2="20"/><line x1="17" y1="4" x2="17" y2="20"/>' +
                '<line x1="2" y1="9" x2="7" y2="9"/><line x1="2" y1="15" x2="7" y2="15"/><line x1="17" y1="9" x2="22" y2="9"/><line x1="17" y1="15" x2="22" y2="15"/>' +
              '</svg>' +
              'Recordings' +
            '</a>' +
            '<a class="drop-item" href="/vrhm_talk.html" data-feature="talk">' +
              '<svg class="drop-item-icon" width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">' +
                '<line x1="9" y1="8" x2="9" y2="2"/><line x1="15" y1="8" x2="15" y2="5"/><rect x="6" y="8" width="12" height="14" rx="2"/><rect x="9" y="11" width="6" height="3"/><line x1="9.5" y1="17" x2="14.5" y2="17"/><line x1="9.5" y1="19.5" x2="14.5" y2="19.5"/>' +
              '</svg>' +
              'Talk' +
            '</a>' +
          '</div>' +

          '<div class="drop-section" data-feature="apps">' +
            '<div class="drop-section-label">Applications Management</div>' +
            '<a class="drop-item" href="/headsets_apps_manager.html" data-feature="apps">' +
              '<svg class="drop-item-icon" width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">' +
                '<path d="M2 3h6a4 4 0 0 1 4 4v14a3 3 0 0 0-3-3H2z"/>' +
                '<path d="M22 3h-6a4 4 0 0 0-4 4v14a3 3 0 0 1 3-3h7z"/>' +
              '</svg>' +
              'Headsets Apps' +
            '</a>' +
            '<a class="drop-item" href="/known_apps_manager.html" data-feature="apps">' +
              '<svg class="drop-item-icon" width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">' +
                '<rect x="3" y="3" width="7" height="7"/><rect x="14" y="3" width="7" height="7"/>' +
                '<rect x="14" y="14" width="7" height="7"/><rect x="3" y="14" width="7" height="7"/>' +
              '</svg>' +
              'Known Apps' +
            '</a>' +
          '</div>' +

          '<div class="drop-section">' +
            '<a class="drop-item" href="/headsets_settings.html#manage">' +
              '<svg class="drop-item-icon" width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">' +
                '<line x1="12" y1="5" x2="12" y2="19"/><line x1="5" y1="12" x2="19" y2="12"/>' +
              '</svg>' +
              'Add New Headset' +
            '</a>' +
          '</div>' +

          '<div class="drop-section">' +
            '<a class="drop-item" href="/help.html">' +
              '<svg class="drop-item-icon" width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">' +
                '<circle cx="12" cy="12" r="10"/><path d="M9.09 9a3 3 0 0 1 5.83 1c0 2-3 3-3 3"/><line x1="12" y1="17" x2="12.01" y2="17"/>' +
              '</svg>' +
              'Help &amp; Diagnostics' +
            '</a>' +
            '<a class="drop-item" href="/benchmark.html">' +
              '<svg class="drop-item-icon" width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">' +
                '<path d="M12 14l4-4"/><path d="M3.34 19a10 10 0 1 1 17.32 0"/>' +
              '</svg>' +
              'Benchmark' +
            '</a>' +
            '<a class="drop-item" href="/vrhm_config.html">' +
              '<svg class="drop-item-icon" width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">' +
                '<circle cx="12" cy="12" r="3"/>' +
                '<path d="M19.4 15a1.65 1.65 0 0 0 .33 1.82l.06.06a2 2 0 0 1-2.83 2.83l-.06-.06a1.65 1.65 0 0 0-1.82-.33 1.65 1.65 0 0 0-1 1.51V21a2 2 0 0 1-4 0v-.09A1.65 1.65 0 0 0 9 19.4a1.65 1.65 0 0 0-1.82.33l-.06.06a2 2 0 0 1-2.83-2.83l.06-.06A1.65 1.65 0 0 0 4.68 15a1.65 1.65 0 0 0-1.51-1H3a2 2 0 0 1 0-4h.09A1.65 1.65 0 0 0 4.6 9a1.65 1.65 0 0 0-.33-1.82l-.06-.06a2 2 0 0 1 2.83-2.83l.06.06A1.65 1.65 0 0 0 9 4.68a1.65 1.65 0 0 0 1-1.51V3a2 2 0 0 1 4 0v.09a1.65 1.65 0 0 0 1 1.51 1.65 1.65 0 0 0 1.82-.33l.06-.06a2 2 0 0 1 2.83 2.83l-.06.06A1.65 1.65 0 0 0 19.4 9a1.65 1.65 0 0 0 1.51 1H21a2 2 0 0 1 0 4h-.09a1.65 1.65 0 0 0-1.51 1z"/>' +
              '</svg>' +
              'App Configuration' +
            '</a>' +
          '</div>' +

          '<div class="drop-section">' +
            '<div class="drop-section-label">Display</div>' +
            '<button class="drop-item" id="theme-toggle-btn">' +
              '<svg class="drop-item-icon" id="theme-toggle-icon" width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">' +
                '<circle cx="12" cy="12" r="5"/>' +
                '<line x1="12" y1="1" x2="12" y2="3"/><line x1="12" y1="21" x2="12" y2="23"/>' +
                '<line x1="4.22" y1="4.22" x2="5.64" y2="5.64"/><line x1="18.36" y1="18.36" x2="19.78" y2="19.78"/>' +
                '<line x1="1" y1="12" x2="3" y2="12"/><line x1="21" y1="12" x2="23" y2="12"/>' +
                '<line x1="4.22" y1="19.78" x2="5.64" y2="18.36"/><line x1="18.36" y1="5.64" x2="19.78" y2="4.22"/>' +
              '</svg>' +
              '<span id="theme-toggle-label">Light Mode</span>' +
            '</button>' +
          '</div>' +

        '</div>' +
      '</div>',

    // Show / hide / repaint the VQA warning chip in the brand area based on the
    // current recommendation snapshot. Called once at page load by initVqaWarning,
    // then on a 30 s poll.
    _vqaWarningUpdate: function () {
      var el = document.getElementById('topbar-vqa-warning');
      if (!el) return;
      // Returns the promise so VRHM.poll can back off on a failure; every error is
      // swallowed inside the chain, so the chip just stays as it was.
      return fetch('/api/vqa/status').then(function (r) { return r.json(); }).then(function (s) {
        // Hidden when VQA is disabled OR when the derived VQO badge is ON (operator
        // chose auto-apply for at least one section, so a warning would just be noise).
        if (!s.enabled || s.enabled_vqo) { el.style.display = 'none'; return; }
        return fetch('/api/vqa/recommendation?_=' + Date.now())
          .then(function (r) { return r.ok ? r.json() : null; })
          .then(function (d) {
            if (!d || !d.Thresholds) { el.style.display = 'none'; return; }
            // Cooldown takes precedence: while the system is settling after an apply
            // or flag toggle, suppress the warning entirely.
            if ((d.CooldownRemaining || 0) > 0) { el.style.display = 'none'; return; }
            var max  = (d.Cpu >= d.Thresholds.CpuMax        || d.Gpu >= d.Thresholds.GpuMax);
            var mit  = (d.Cpu >= d.Thresholds.CpuMitigation || d.Gpu >= d.Thresholds.GpuMitigation);
            var lbl  = document.getElementById('topbar-vqa-warning-label');
            if (max) {
              el.style.display       = 'inline-flex';
              el.style.background    = '#dc2626';
              el.style.color         = '#ffffff';
              el.style.borderColor   = '#dc2626';
              if (lbl) lbl.textContent = 'MITIGATION REQUIRED';
              el.title = 'CPU/GPU above maximum threshold - immediate quality reduction required';
            } else if (mit) {
              el.style.display       = 'inline-flex';
              el.style.background    = 'rgba(250,204,21,0.18)';
              el.style.color         = '#b45309';
              el.style.borderColor   = 'rgba(250,204,21,0.55)';
              if (lbl) lbl.textContent = 'MITIGATION RECOMMENDED';
              el.title = 'CPU/GPU above mitigation threshold - quality reduction recommended';
            } else {
              el.style.display = 'none';
            }
          });
      }).catch(function () { /* api or json unreachable - leave hidden */ });
    },

    // Public initializer. Self-invoked below so individual pages do not need to
    // call it - the chip just maintains itself everywhere the topbar is used.
    initVqaWarning: function () {
      // 30 s guarded poll (no overlap, paused while the tab is hidden, backoff on error).
      // vrhm_common.js is loaded on demand: most pages include topbar.js on its own.
      function startPoll() {
        TopBar._vqaPoller = VRHM.poll(function () { return TopBar._vqaWarningUpdate(); },
          { intervalMs: 30000, maxBackoffMs: 120000 });
      }
      function boot() {
        if (window.VRHM) { startPoll(); return; }
        var s = document.createElement('script');
        s.src = '/assets/vrhm_common.js';
        s.onload = startPoll;
        document.head.appendChild(s);
      }
      if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', boot);
      else boot();
    }
  };

  // The navigation tabs of the top bar, the same on every page and in this order: Talk (shown only when the
  // Talk feature is on), Monitoring, Headset Settings (with its menu), Config (with its menu). Every page
  // writes this one string, so a page can no longer miss a tab. Links of optional features carry
  // data-feature="talk|kiosks|apps|vqa" so a page script can hide the ones of a disabled feature.
  TopBar.navHTML = TopBar.monitoringBtnHTML + TopBar.manageDevicesBtnHTML + TopBar.configMenuHTML;

  // Auto-init the VQA warning chip for every page that loads topbar.js.
  TopBar.initVqaWarning();

  // Auto-fit: when the bar overflows, hide labels progressively (tb-tight, then tb-min)
  // so the right-hand buttons (Config dropdown) always stay on screen and clickable.
  TopBar.initAutoFit = function () {
    var raf = 0;
    function fit() {
      var bar = document.querySelector('.topbar');
      if (!bar) return;
      bar.classList.remove('tb-tight', 'tb-min');
      var over = function () { return bar.scrollWidth > bar.clientWidth + 1; };
      if (!over()) return;
      bar.classList.add('tb-tight');
      if (!over()) return;
      bar.classList.add('tb-min');
    }
    function schedule() {
      if (raf) return;
      raf = requestAnimationFrame(function () { raf = 0; fit(); });
    }
    TopBar._autoFitSchedule = schedule;
    function boot() {
      var bar = document.querySelector('.topbar');
      if (!bar) return;
      fit();
      if (window.ResizeObserver) new ResizeObserver(schedule).observe(document.documentElement);
      window.addEventListener('resize', schedule);
      window.addEventListener('load', schedule);
      if (document.fonts && document.fonts.ready) document.fonts.ready.then(schedule);
    }
    if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', boot);
    else boot();
  };
  TopBar.initAutoFit();

  // Talk button (see monitoringBtnHTML): shown only when PTT.enabled is on. The answer is kept
  // 60 s in sessionStorage so moving between pages costs no extra request. When the HTTPS
  // Talk front is off, the button opens the HTTP Talk page (works on this PC only).
  TopBar.initTalkButton = function () {
    var KEY = 'vrhm_talk_btn', MAX_AGE = 60000;
    function apply(state) {
      var btn = document.getElementById('topbar-talk-btn');
      if (!btn || !state) return;
      btn.style.display = state.enabled ? '' : 'none';
      btn.setAttribute('href', state.https ? '/talk_trust.html' : '/vrhm_talk.html');
      if (state.enabled && typeof TopBar._autoFitSchedule === 'function') TopBar._autoFitSchedule();
    }
    function boot() {
      if (!document.getElementById('topbar-talk-btn')) return;
      var cached = null;
      try { cached = JSON.parse(sessionStorage.getItem(KEY) || 'null'); } catch (e) { cached = null; }
      if (cached && (Date.now() - cached.at) < MAX_AGE) { apply(cached); return; }
      fetch('/api/voice/config', { cache: 'no-store' })
        .then(function (r) { return r.ok ? r.json() : null; })
        .then(function (c) {
          if (!c || !c.ok) return;
          var state = {
            at: Date.now(),
            enabled: !!(c.settings && c.settings.enabled),
            https: !!(c.https && c.https.enabled)
          };
          try { sessionStorage.setItem(KEY, JSON.stringify(state)); } catch (e) {}
          apply(state);
        })
        .catch(function () {});
    }
    if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', boot);
    else boot();
  };
  TopBar.initTalkButton();

  // The Talk button takes the colour of the team of the call while a Talk page of this browser is in
  // a call: the Talk page calls setTalkColor itself, the other pages hear the call state on the
  // BroadcastChannel 'vrhm-call' (call_mode.js link, joined.color). '' = back to the normal button.
  var talkOwn = '', talkPeers = {};
  function talkPaint() {
    var btn = document.getElementById('topbar-talk-btn');
    if (!btn) return;
    var c = talkOwn, at = -1, now = Date.now();
    if (!c) Object.keys(talkPeers).forEach(function (k) {
      var p = talkPeers[k];
      if (now - p.seen > 6000) { delete talkPeers[k]; return; }
      if (p.color && p.at > at) { at = p.at; c = p.color; }
    });
    if (!/^#[0-9a-fA-F]{6}$/.test(c || '')) c = '';
    if (c) {
      var r = parseInt(c.substr(1, 2), 16), g = parseInt(c.substr(3, 2), 16), b = parseInt(c.substr(5, 2), 16);
      btn.style.background = c; btn.style.borderColor = c;
      btn.style.color = (r * 299 + g * 587 + b * 114) / 1000 > 150 ? '#111' : '#fff';
      btn.classList.add('topbar-talk-live');
    } else {
      btn.style.background = ''; btn.style.borderColor = ''; btn.style.color = '';
      btn.classList.remove('topbar-talk-live');
    }
  }
  TopBar.setTalkColor = function (c) { c = c || ''; if (c === talkOwn) return; talkOwn = c; talkPaint(); };
  (function () {
    var ch = null;
    try { ch = new BroadcastChannel('vrhm-call'); } catch (e) { ch = null; }
    if (!ch) return;
    ch.onmessage = function (e) {
      var m = e.data || {};
      if (!m.from) return;
      if (m.kind === 'state') {
        if (m.joined && m.joined.color) talkPeers[m.from] = { color: m.joined.color, at: m.joined.at || 0, seen: Date.now() };
        else delete talkPeers[m.from];
        talkPaint();
      } else if (m.kind === 'gone') { delete talkPeers[m.from]; talkPaint(); }
    };
    try { ch.postMessage({ kind: 'hello', from: 'topbar' + Math.random().toString(36).slice(2, 8), op: '' }); } catch (e) {}
    setInterval(talkPaint, 3000);
  })();

  // Auto-highlight the topbar button/dropdown item matching the current page.
  document.addEventListener('DOMContentLoaded', function () {
    var path = window.location.pathname.replace(/\/$/, '') || '/';

    // Pages that have a dedicated standalone topbar button
    var BTN_MAP = {
      '/headsets_monitoring.html': 'headsets-monitoring-btn',
      '/headsets_settings.html':   'headset-settings-btn',
      '/vrhm_talk.html':           'topbar-talk-btn'
    };

    if (BTN_MAP[path]) {
      var btn = document.getElementById(BTN_MAP[path]);
      if (btn) btn.classList.add('active');
    }

    // Highlight any dropdown item whose href matches (strip hash anchors before comparing)
    var anyDropActive = false;
    document.querySelectorAll('.drop-item[href]').forEach(function (a) {
      var href = a.getAttribute('href').split('#')[0];
      if (href === path) { a.classList.add('active'); anyDropActive = true; }
    });

    // If the active page has no standalone button, highlight Config toggle as a hint
    if (anyDropActive && !BTN_MAP[path]) {
      var configBtn = document.getElementById('actions-toggle');
      if (configBtn) configBtn.classList.add('active');
    }
  });

  // Wire up Config dropdown toggle (runs after DOM is ready)
  document.addEventListener('DOMContentLoaded', function () {
    var toggle   = document.getElementById('actions-toggle');
    var dropdown = document.getElementById('actions-dropdown');
    if (!toggle || !dropdown) return;
    toggle.addEventListener('click', function (e) {
      e.stopPropagation();
      var open = dropdown.classList.toggle('open');
      toggle.classList.toggle('open', open);
    });
    document.addEventListener('click', function () {
      dropdown.classList.remove('open');
      toggle.classList.remove('open');
    });

    // Headset Settings dropdown quick-action buttons
    function _refreshHeadsetPage() {
      if (typeof pollHeadsetsCsv    === 'function') pollHeadsetsCsv();
      if (typeof pollInfosCsv       === 'function') pollInfosCsv();
      // Status dots come from a different poll than the two above, and the backend needs
      // ~1-1.5s to rewrite the CSV that serves them.
      if (typeof pollHeadsetsStatus === 'function') setTimeout(pollHeadsetsStatus, 1500);
    }
    var hsStartAll = document.getElementById('hs-start-all-btn');
    if (hsStartAll) {
      hsStartAll.addEventListener('click', function (e) {
        e.stopPropagation();
        TopBar.apiPost('/api/start-scrcpy-all', 'Start Scrcpy All', hsStartAll, _refreshHeadsetPage);
      });
    }
    var hsStopAll = document.getElementById('hs-stop-all-btn');
    if (hsStopAll) {
      hsStopAll.addEventListener('click', function (e) {
        e.stopPropagation();
        TopBar.apiPost('/api/stop-scrcpy-all', 'Stop Scrcpy All', hsStopAll, _refreshHeadsetPage);
      });
    }
    var hsShutdownAll = document.getElementById('hs-shutdown-all-btn');
    if (hsShutdownAll) {
      hsShutdownAll.addEventListener('click', function (e) {
        e.stopPropagation();
        if (typeof TopBar._shutdownAllOverride === 'function') {
          TopBar._shutdownAllOverride();
        } else {
          TopBar._showShutdownAllModal(hsShutdownAll);
        }
      });
    }

    // Theme toggle
    function _updateThemeBtn() {      var lbl = document.getElementById('theme-toggle-label');
      var ico = document.getElementById('theme-toggle-icon');
      var isLight = document.documentElement.getAttribute('data-theme') === 'light';
      if (lbl) lbl.textContent = isLight ? 'Dark Mode' : 'Light Mode';
      if (ico) ico.innerHTML = isLight
        ? '<path d="M21 12.79A9 9 0 1 1 11.21 3 7 7 0 0 0 21 12.79z"/>'
        : '<circle cx="12" cy="12" r="5"/>' +
          '<line x1="12" y1="1" x2="12" y2="3"/><line x1="12" y1="21" x2="12" y2="23"/>' +
          '<line x1="4.22" y1="4.22" x2="5.64" y2="5.64"/><line x1="18.36" y1="18.36" x2="19.78" y2="19.78"/>' +
          '<line x1="1" y1="12" x2="3" y2="12"/><line x1="21" y1="12" x2="23" y2="12"/>' +
          '<line x1="4.22" y1="19.78" x2="5.64" y2="18.36"/><line x1="18.36" y1="5.64" x2="19.78" y2="4.22"/>';
    }
    _updateThemeBtn();
    var themeBtn = document.getElementById('theme-toggle-btn');
    if (themeBtn) {
      themeBtn.addEventListener('click', function (e) {
        e.stopPropagation();
        var isLight = document.documentElement.getAttribute('data-theme') === 'light';
        if (isLight) {
          document.documentElement.removeAttribute('data-theme');
          try { localStorage.setItem('vrm-theme', 'dark'); } catch (e) {}
        } else {
          document.documentElement.setAttribute('data-theme', 'light');
          try { localStorage.setItem('vrm-theme', 'light'); } catch (e) {}
        }
        _updateThemeBtn();
      });
    }

    // Cross-tab theme sync: update this page when another tab changes the theme
    try {
      window.addEventListener('storage', function(e) {
        if (e.key !== 'vrm-theme') return;
        if (e.newValue === 'light') {
          document.documentElement.setAttribute('data-theme', 'light');
        } else {
          document.documentElement.removeAttribute('data-theme');
        }
        _updateThemeBtn();
      });
    } catch(e) {}
  });

  // Utility for pages: TopBar.apiPost(url, label, btn, onSuccess) - POST with visual feedback
  // onSuccess is an optional callback called after a successful response.
  // Every POST carries X-VRHM-Action: power, which the power routes (app restart / shutdown, web
  // server restart...) require: a page of another site cannot send it (CSRF guard, web_routes.ps1).
  window.TopBar.apiPost = function(url, label, btn, onSuccess) {
    if (btn) { btn.disabled = true; btn.style.opacity = '0.6'; }
    var origHTML = btn ? btn.innerHTML : '';
    fetch(url, { method: 'POST', headers: { 'X-VRHM-Action': 'power' } })
      .then(function(r) { return r.json(); })
      .then(function(j) {
        if (j && j.ok) {
          if (btn) btn.innerHTML = btn.innerHTML.replace(/>[^<]*(<\/button>)?$/, function(m) { return '>Done' + (m.indexOf('</') !== -1 ? '</button>' : ''); });
          setTimeout(function() { if (btn) { btn.innerHTML = origHTML; btn.disabled = false; btn.style.opacity = ''; } }, 2000);
          if (typeof onSuccess === 'function') onSuccess();
        } else {
          if (btn) { btn.disabled = false; btn.style.opacity = ''; }
          alert((label || 'Action') + ' failed: ' + (j && j.error ? j.error : 'unknown error'));
        }
      })
      .catch(function() {
        if (btn) { btn.disabled = false; btn.style.opacity = ''; }
        alert((label || 'Action') + ': server unreachable.');
      });
  };

  // Kiosk row of the shutdown-all modals (this one and headsets_settings.html).
  // Only kiosks that ever reported an advanced agent can power off (same rule as
  // hasAdvancedAgent() on kiosk_screens.html); none -> the row stays greyed out.
  // Calls onReady(ids) with the ids that can be shut down.
  window.TopBar._loadShutdownKiosks = function(rowEl, chkEl, labelEl, onReady) {
    function esc(s) { return String(s == null ? '' : s).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
    function setState(kiosks) {
      var ids = kiosks.map(function(k) { return k.ID; });
      var names = kiosks.map(function(k) { return k.Name || k.IPAddress || ('#' + k.ID); });
      chkEl.checked  = false;
      chkEl.disabled = ids.length === 0;
      rowEl.classList.toggle('is-disabled', ids.length === 0);
      rowEl.title = ids.length === 0
        ? 'No kiosk computer with the VRHM kiosk agent is registered.'
        : names.join(', ');
      labelEl.innerHTML = ids.length === 0
        ? 'Also shutdown kiosk computers (none available)'
        : 'Also shutdown kiosk computers (' + ids.length + '): ' + esc(names.join(', '));
      if (typeof onReady === 'function') onReady(ids);
    }
    fetch('/api/kiosks?_=' + Date.now()).then(function(r) { return r.json(); }).then(function(d) {
      var list = (d && Array.isArray(d.kiosks)) ? d.kiosks : [];
      setState(list.filter(function(k) { return k && k.Advanced; }));
    }).catch(function() { setState([]); });
  };

  // One-line summary of the kiosk part of a /api/shutdown-all answer.
  window.TopBar._kioskShutdownSummary = function(data, requested) {
    if (!requested) return '';
    var list = (data && Array.isArray(data.kiosks)) ? data.kiosks : [];
    var ok = list.filter(function(k) { return k && k.ok; }).length;
    var txt = ' Kiosks: ' + ok + '/' + requested + ' ordered';
    var notDelivered = list.filter(function(k) { return k && k.ok && k.delivered === false; }).length;
    if (notDelivered > 0) txt += ' (' + notDelivered + ' not yet collected by its agent)';
    var err = list.filter(function(k) { return k && !k.ok && k.error; })[0];
    if (err) txt += ' - ' + err.error;
    return txt + '.';
  };

  // Shutdown-all modal: headset checklist + YES guard + optional app shutdown.
  // CSS is injected by the style block above; HTML uses .shutdown-all-modal__ classes
  // shared with headsets_settings.html so both entry points render identically.
  window.TopBar._showShutdownAllModal = function() {
    var existing = document.getElementById('vrhm-shutdown-modal');
    if (existing) existing.remove();

    var powerIcon = '<svg width="11" height="11" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round"><path d="M18.36 6.64a9 9 0 1 1-12.73 0"/><line x1="12" y1="2" x2="12" y2="12"/></svg>';

    var overlay = document.createElement('div');
    overlay.id        = 'vrhm-shutdown-modal';
    overlay.className = 'shutdown-all-modal';
    overlay.innerHTML =
      '<div class="shutdown-all-modal__box">' +
        '<div class="shutdown-all-modal__title">' +
          '<svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round">' +
            '<path d="M18.36 6.64a9 9 0 1 1-12.73 0"/><line x1="12" y1="2" x2="12" y2="12"/>' +
          '</svg>Shutdown ALL headsets?' +
        '</div>' +
        '<div class="shutdown-all-modal__sub">This will power off every ADB-connected headset.</div>' +
        '<div id="vrhm-sd-list"></div>' +
        '<label class="shutdown-all-modal__app-row shutdown-all-modal__kiosk-row is-disabled" id="vrhm-sd-kiosk-row" data-feature="kiosks">' +
          '<input type="checkbox" id="vrhm-sd-kiosk-chk" disabled>' +
          '<span id="vrhm-sd-kiosk-label">Also shutdown kiosk computers (checking...)</span>' +
        '</label>' +
        '<label class="shutdown-all-modal__app-row" id="vrhm-sd-app-row">' +
          '<input type="checkbox" id="vrhm-sd-app-chk">' +
          '<span>Also shutdown VRHM application</span>' +
        '</label>' +
        '<div class="shutdown-all-modal__app-row-note" id="vrhm-sd-app-note" style="display:none">Included automatically - host shutdown closes the application too.</div>' +
        '<label class="shutdown-all-modal__host-row" id="vrhm-sd-host-row">' +
          '<input type="checkbox" id="vrhm-sd-host-chk">' +
          powerIcon +
          '<span>Shutdown the VRHM Host server</span>' +
        '</label>' +
        '<div class="shutdown-all-modal__confirm-row" id="vrhm-sd-confirm-row">' +
          'Type <strong>YES</strong> to confirm:' +
          '<input class="shutdown-all-modal__input" id="vrhm-sd-input" type="text" placeholder="YES" autocomplete="off" spellcheck="false">' +
        '</div>' +
        '<div class="shutdown-all-modal__actions">' +
          '<button class="vrhm-sd-btn" id="vrhm-sd-cancel">Cancel</button>' +
          '<button class="vrhm-sd-btn danger" id="vrhm-sd-confirm" disabled>Shutdown All</button>' +
        '</div>' +
        '<div class="shutdown-all-modal__status" id="vrhm-sd-status" style="display:none"></div>' +
      '</div>';

    document.body.appendChild(overlay);

    var listEl    = document.getElementById('vrhm-sd-list');
    var inputEl   = document.getElementById('vrhm-sd-input');
    var appChk    = document.getElementById('vrhm-sd-app-chk');
    var appRow    = document.getElementById('vrhm-sd-app-row');
    var appNote   = document.getElementById('vrhm-sd-app-note');
    var hostChk   = document.getElementById('vrhm-sd-host-chk');
    var hostRow   = document.getElementById('vrhm-sd-host-row');
    var confirmBtn= document.getElementById('vrhm-sd-confirm');
    var cancelBtn = document.getElementById('vrhm-sd-cancel');
    var statusEl  = document.getElementById('vrhm-sd-status');
    var kioskRow  = document.getElementById('vrhm-sd-kiosk-row');
    var kioskChk  = document.getElementById('vrhm-sd-kiosk-chk');
    var kioskIds  = [];

    function updateBtn() {
      var anyHeadset = !!listEl.querySelector('.vrhm-sd-chk:checked');
      var ok = inputEl.value === 'YES' && (anyHeadset || kioskChk.checked || appChk.checked || hostChk.checked);
      confirmBtn.disabled = !ok;
    }

    TopBar._loadShutdownKiosks(kioskRow, kioskChk, document.getElementById('vrhm-sd-kiosk-label'),
      function(ids) { kioskIds = ids; updateBtn(); });
    kioskChk.addEventListener('change', updateBtn);

    // Shutting down the host powers off the app too - auto-check and lock that row.
    function setHostChecked(val) {
      hostChk.checked = val;
      appChk.disabled = val;
      if (val) appChk.checked = true;
      appRow.classList.toggle('is-disabled', val);
      appNote.style.display = val ? 'block' : 'none';
      updateBtn();
    }

    // Dedicated second confirmation before arming the host-shutdown checkbox: this is the
    // most destructive, least reversible action in the app (physically powers off the PC).
    function showHostWarnModal() {
      var existing = document.getElementById('vrhm-host-warn-modal');
      if (existing) existing.remove();
      var warnOverlay = document.createElement('div');
      warnOverlay.id        = 'vrhm-host-warn-modal';
      warnOverlay.className = 'host-warn-modal';
      warnOverlay.innerHTML =
        '<div class="host-warn-modal__box">' +
          '<svg class="host-warn-modal__icon" width="46" height="46" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round">' +
            '<path d="M10.29 3.86 1.82 18a2 2 0 0 0 1.71 3h16.94a2 2 0 0 0 1.71-3L13.71 3.86a2 2 0 0 0-3.42 0z"/>' +
            '<line x1="12" y1="9" x2="12" y2="13"/><line x1="12" y1="17" x2="12.01" y2="17"/>' +
          '</svg>' +
          '<div class="host-warn-modal__title">Shutdown the physical host computer?</div>' +
          '<div class="host-warn-modal__text">This powers off the <strong>Windows PC running VR HEADSET MANAGER</strong> itself, not just the application. Streaming, OBS capture and this web dashboard all go down with it, and the PC must be turned back on manually.</div>' +
          '<div class="host-warn-modal__actions">' +
            '<button class="vrhm-sd-btn danger" id="vrhm-host-warn-confirm">Yes, shutdown the host computer</button>' +
            '<button class="vrhm-sd-btn" id="vrhm-host-warn-cancel">Cancel</button>' +
          '</div>' +
        '</div>';
      document.body.appendChild(warnOverlay);
      function closeWarn() { warnOverlay.remove(); }
      document.getElementById('vrhm-host-warn-cancel').addEventListener('click', closeWarn);
      warnOverlay.addEventListener('click', function(e) { if (e.target === warnOverlay) closeWarn(); });
      document.getElementById('vrhm-host-warn-confirm').addEventListener('click', function() {
        closeWarn();
        setHostChecked(true);
      });
    }

    hostRow.addEventListener('click', function(e) {
      e.preventDefault();
      if (hostChk.checked) { setHostChecked(false); } else { showHostWarnModal(); }
    });

    function renderList(connected) {
      if (!connected || connected.length === 0) {
        listEl.innerHTML = '<div class="shutdown-all-modal__empty">No connected headset to shutdown.</div>';
        return;
      }
      var items = connected.map(function(dn) {
        var safe = dn.replace(/&/g, '&amp;').replace(/"/g, '&quot;');
        return '<label class="shutdown-all-modal__list-item">' +
          '<input type="checkbox" class="vrhm-sd-chk" data-dn="' + safe + '" checked>' +
          powerIcon + dn.replace(/_/g, ' ') + '</label>';
      }).join('');
      listEl.innerHTML = '<div class="shutdown-all-modal__list">' + items + '</div>';
      listEl.addEventListener('change', updateBtn);
    }

    // Fetch connected headsets - API returns an array of {display_name, adb, ...}
    fetch('/api/headsets-status').then(function(r) { return r.json(); }).then(function(items) {
      var connected = [];
      if (Array.isArray(items)) {
        items.forEach(function(item) {
          if (item && item.adb && item.display_name) connected.push(item.display_name);
        });
      }
      renderList(connected);
      updateBtn();
      setTimeout(function() { if (inputEl) inputEl.focus(); }, 50);
    }).catch(function() {
      listEl.innerHTML = '<div class="shutdown-all-modal__empty">Could not load headset status.</div>';
      updateBtn();
    });

    inputEl.addEventListener('input', updateBtn);
    appChk.addEventListener('change', updateBtn);

    function close() { overlay.remove(); }
    cancelBtn.addEventListener('click', close);
    overlay.addEventListener('click', function(e) { if (e.target === overlay) close(); });
    document.addEventListener('keydown', function onEsc(e) {
      if (e.key === 'Escape' && document.getElementById('vrhm-shutdown-modal')) { close(); document.removeEventListener('keydown', onEsc); }
    });

    confirmBtn.addEventListener('click', function() {
      var hostShutdown    = hostChk.checked;
      var alsoShutdownApp = appChk.checked;
      var selected = Array.from(listEl.querySelectorAll('.vrhm-sd-chk:checked')).map(function(c) { return c.dataset.dn; });
      var kiosks   = kioskChk.checked ? kioskIds.slice() : [];
      statusEl.style.display = 'block';
      confirmBtn.disabled = true;
      cancelBtn.disabled  = true;

      if (selected.length === 0 && kiosks.length === 0) {
        if (hostShutdown) {
          statusEl.textContent = 'Shutting down host computer...';
          fetch('/api/host-shutdown', { method: 'POST', headers: { 'X-VRHM-Action': 'power' } }).catch(function() {});
        } else if (alsoShutdownApp) {
          statusEl.textContent = 'Shutting down application...';
          fetch('/api/app-shutdown', { method: 'POST', headers: { 'X-VRHM-Action': 'power' } }).catch(function() {});
        } else {
          statusEl.textContent = 'Nothing to do.';
        }
        setTimeout(close, 1500);
        return;
      }

      var what = selected.length > 0 && kiosks.length > 0 ? 'selected headsets and ' + kiosks.length + ' kiosk computer(s)'
               : (kiosks.length > 0 ? kiosks.length + ' kiosk computer(s)' : 'selected headsets');
      statusEl.textContent = 'Shutting down ' + what + (hostShutdown ? ', then the host computer...' : '...') +
        (kiosks.length > 0 && (hostShutdown || alsoShutdownApp) ? ' (waiting for the kiosks to collect the order)' : '');
      fetch('/api/shutdown-all', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', 'X-VRHM-Action': 'power' },
        body: JSON.stringify({ headsets: selected, kiosks: kiosks, waitKiosks: hostShutdown, alsoShutdownApp: hostShutdown ? false : alsoShutdownApp })
      }).then(function(r) { return r.json(); }).then(function(data) {
        statusEl.textContent = data.ok ? ('Done. Shutdown ordered.' + TopBar._kioskShutdownSummary(data, kiosks.length)) : ('Error: ' + (data.error || 'unknown'));
        if (hostShutdown) fetch('/api/host-shutdown', { method: 'POST', headers: { 'X-VRHM-Action': 'power' } }).catch(function() {});
        cancelBtn.disabled = false;
        setTimeout(close, kiosks.length > 0 ? 4000 : 2000);
      }).catch(function() {
        statusEl.textContent = 'Request failed.';
        cancelBtn.disabled = false;
      });
    });
  };

  // ---------------------------------------------------------------------------------------
  // Firewall block banner. Windows writes an inbound Block rule when someone answers Cancel to
  // its firewall popup; it overrides every Allow rule, so the headsets cannot reach MediaMTX
  // (push to talk, restream) or adb. GET /api/firewall/blocks (polled every 60 s, the server
  // caches it too) lists the rules that hit THIS install; a banner under the topbar says which
  // program or port is blocked and why it matters, then offers the fix: a button when the
  // server runs as administrator (POST /api/firewall/blocks/remove), else the command to copy
  // and run in an administrator PowerShell. Every server string goes in with textContent. Like
  // the VQA chip it maintains itself on every page that loads topbar.js; pages without a
  // visible topbar (kiosk wall, overlays) show nothing. Dismiss hides it for this browser
  // session until the set of blocking rules changes.
  // ---------------------------------------------------------------------------------------
  TopBar.firewallBanner = {
    el: null,
    lastKey: '',

    _css: function () {
      if (document.getElementById('vrhm-fw-css')) return;
      var s = document.createElement('style');
      s.id = 'vrhm-fw-css';
      s.textContent = [
        '#vrhm-fw-banner{display:none;position:relative;z-index:150;box-sizing:border-box;padding:10px 44px 10px 16px;background:#7f1d1d;color:#fee2e2;border-bottom:1px solid #ef4444;font-size:12.5px;line-height:1.5}',
        '#vrhm-fw-banner .fw-title{font-weight:700;font-size:13px;color:#fff;margin-bottom:2px}',
        '#vrhm-fw-banner .fw-why{margin-bottom:6px}',
        '#vrhm-fw-banner ul{margin:0 0 8px 18px;padding:0}',
        '#vrhm-fw-banner li{margin:1px 0}',
        '#vrhm-fw-banner code{font-family:Consolas,monospace;background:rgba(0,0,0,.35);padding:1px 5px;border-radius:4px;word-break:break-all}',
        '#vrhm-fw-banner .fw-cmd{display:block;margin:4px 0 6px;padding:6px 8px;user-select:all}',
        '#vrhm-fw-banner button{font:inherit;font-weight:600;padding:5px 12px;border-radius:6px;border:1px solid rgba(255,255,255,.5);background:rgba(255,255,255,.12);color:#fff;cursor:pointer;margin-right:8px}',
        '#vrhm-fw-banner button:hover{background:rgba(255,255,255,.25)}',
        '#vrhm-fw-banner button:disabled{opacity:.5;cursor:default}',
        '#vrhm-fw-banner .fw-close{position:absolute;top:6px;right:10px;margin:0;padding:0 8px;font-size:16px;line-height:22px;border:0;background:transparent}',
        '#vrhm-fw-banner .fw-msg{margin-left:4px;font-weight:600}'
      ].join('');
      document.head.appendChild(s);
    },

    _mount: function () {
      var self = TopBar.firewallBanner;
      if (self.el && self.el.isConnected) return self.el;
      var bar = document.querySelector('.topbar');
      if (!bar || bar.offsetParent === null && getComputedStyle(bar).display === 'none') return null;
      self._css();
      var el = document.createElement('div');
      el.id = 'vrhm-fw-banner';
      el.setAttribute('role', 'alert');
      bar.parentNode.insertBefore(el, bar.nextSibling);
      self.el = el;
      return el;
    },

    _node: function (tag, text, cls) {
      var n = document.createElement(tag);
      if (text != null) n.textContent = text;
      if (cls) n.className = cls;
      return n;
    },

    _copy: function (text, done) {
      function fallback() {
        var ta = document.createElement('textarea');
        ta.value = text; ta.style.position = 'fixed'; ta.style.opacity = '0';
        document.body.appendChild(ta); ta.select();
        try { document.execCommand('copy'); } catch (e) {}
        document.body.removeChild(ta); done();
      }
      if (navigator.clipboard && window.isSecureContext) navigator.clipboard.writeText(text).then(done, fallback);
      else fallback();
    },

    render: function (s) {
      var self = TopBar.firewallBanner;
      if (!s || !s.ok || !s.count) {
        if (self.el) self.el.style.display = 'none';
        return;
      }
      var key = (s.blocks || []).map(function (b) { return b.name; }).sort().join('|');
      var dismissed = '';
      try { dismissed = sessionStorage.getItem('vrhm-fw-dismissed') || ''; } catch (e) {}
      if (dismissed === key) { if (self.el) self.el.style.display = 'none'; return; }
      var el = self._mount();
      if (!el) return;
      self.lastKey = key;
      var N = self._node;
      el.textContent = '';

      el.appendChild(N('div', s.title, 'fw-title'));
      el.appendChild(N('div', s.why, 'fw-why'));
      var ul = N('ul');
      (s.groups || []).forEach(function (g) {
        var li = N('li');
        li.appendChild(N('code', g.target));
        li.appendChild(document.createTextNode(' - ' + g.impact + (g.count > 1 ? ' (' + g.count + ')' : '')));
        ul.appendChild(li);
      });
      el.appendChild(ul);

      var t = s.texts || {};
      var msg = N('span', '', 'fw-msg');
      if (s.removableCount > 0) {
        if (s.elevated) {
          var fix = N('button', t.fixButton || 'Remove these rules');
          fix.addEventListener('click', function () {
            if (!window.confirm(String(t.fixConfirm || '{0}').replace('{0}', s.removableCount))) return;
            fix.disabled = true;
            // The custom header is the CSRF guard: the server refuses the POST without it.
            fetch('/api/firewall/blocks/remove', { method: 'POST', headers: { 'X-VRHM-Action': 'firewall-remove' } })
              .then(function (r) { return r.json(); })
              .then(function (j) {
                if (j && !j.ok) { msg.textContent = (j.message || j.error || '') + ' ' + (t.removeFailed || ''); fix.disabled = false; }
                // Fresh state from the server (force=1), whatever the POST answered.
                return fetch('/api/firewall/blocks?force=1').then(function (r) { return r.json(); }).then(function (st) { self.render(st); });
              })
              .catch(function () { fix.disabled = false; });
          });
          el.appendChild(fix);
        } else {
          el.appendChild(N('div', (s.commandIntro || '') + ' ' + (s.needsAdminText || '')));
          el.appendChild(N('code', s.command, 'fw-cmd'));
          var cp = N('button', t.copyButton || 'Copy command');
          cp.addEventListener('click', function () {
            self._copy(s.command, function () { msg.textContent = t.copied || 'Copied'; });
          });
          el.appendChild(cp);
        }
      }
      if (s.portDataIncomplete) el.appendChild(N('div', s.incompleteText, 'fw-why'));
      el.appendChild(msg);

      var x = N('button', '\u00d7', 'fw-close');
      x.setAttribute('aria-label', 'Dismiss');
      x.addEventListener('click', function () {
        try { sessionStorage.setItem('vrhm-fw-dismissed', key); } catch (e) {}
        el.style.display = 'none';
      });
      el.appendChild(x);
      el.style.display = 'block';
    },

    update: function () {
      return fetch('/api/firewall/blocks').then(function (r) { return r.json(); })
        .then(function (s) { TopBar.firewallBanner.render(s); })
        .catch(function () { /* server unreachable: leave the banner as it is */ });
    },

    init: function () {
      function startPoll() {
        TopBar._fwPoller = VRHM.poll(function () { return TopBar.firewallBanner.update(); },
          { intervalMs: 60000, maxBackoffMs: 300000 });
      }
      function boot() {
        if (window.VRHM) { startPoll(); return; }
        var s = document.createElement('script');
        s.src = '/assets/vrhm_common.js';
        s.onload = startPoll;
        document.head.appendChild(s);
      }
      if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', boot);
      else boot();
    }
  };
  TopBar.firewallBanner.init();

}());
