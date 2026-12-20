// hotkey.js - the talk hotkey (config.json PTT.hotkey), shared by the config page and the Talk page.
// The value is a KeyboardEvent.code ('Space', 'F9', 'KeyT', 'Numpad0'...). Older values typed by hand
// ('Space', 't', 'F9') still match. No modifiers: the Talk page ignores keys held with Ctrl, Alt or Meta.
// Matching uses the code (the physical key, the same on every layout); the label shows the key as THIS keyboard
// prints it (an AZERTY A is the code KeyQ): navigator.keyboard.getLayoutMap() where the browser has it (Chrome, Edge
// on HTTPS or localhost), else the character typed when the key was set on this device (localStorage
// vrhm-hotkey-labels), else the US name of the code.
// window.VRHMHotkey = { label(code), matches(event, value), refusal(event), capture(onKey, onCancel), onLayout(fn) }.
(function () {
  'use strict';
  var NAMES = {
    Space: 'Space', Enter: 'Enter', Backspace: 'Backspace', Delete: 'Delete', Insert: 'Insert', Home: 'Home', End: 'End',
    PageUp: 'Page Up', PageDown: 'Page Down', ArrowUp: 'Up arrow', ArrowDown: 'Down arrow', ArrowLeft: 'Left arrow',
    ArrowRight: 'Right arrow', CapsLock: 'Caps Lock', ScrollLock: 'Scroll Lock', Pause: 'Pause', ContextMenu: 'Menu',
    Backquote: '`', Minus: '-', Equal: '=', BracketLeft: '[', BracketRight: ']', Backslash: '\\', Semicolon: ';',
    Quote: "'", Comma: ',', Period: '.', Slash: '/', IntlBackslash: '<', NumpadAdd: 'Num +', NumpadSubtract: 'Num -',
    NumpadMultiply: 'Num *', NumpadDivide: 'Num /', NumpadDecimal: 'Num .', NumpadEnter: 'Num Enter'
  };
  // Keys the browser or the page keep for themselves.
  var REFUSED = { Tab: 'moves between fields', Escape: 'cancels', F5: 'reloads the page', F11: 'full screen', F12: 'developer tools' };
  var MODIFIERS = { ShiftLeft: 1, ShiftRight: 1, ControlLeft: 1, ControlRight: 1, AltLeft: 1, AltRight: 1, MetaLeft: 1, MetaRight: 1, OSLeft: 1, OSRight: 1 };

  var LABELS_KEY = 'vrhm-hotkey-labels', layout = null, layoutFns = [];
  function seen() { try { return JSON.parse(localStorage.getItem(LABELS_KEY) || '{}') || {}; } catch (e) { return {}; } }
  function remember(code, key) {
    if (!code || !key || key.length !== 1 || key === ' ') return;
    try { var m = seen(); m[code] = key.toUpperCase(); localStorage.setItem(LABELS_KEY, JSON.stringify(m)); } catch (e) {}
  }
  try {
    if (navigator.keyboard && navigator.keyboard.getLayoutMap) {
      navigator.keyboard.getLayoutMap().then(function (m) {
        layout = m;
        layoutFns.forEach(function (fn) { try { fn(); } catch (e) {} });
      }, function () {});
    }
  } catch (e) {}
  // fn() runs once the keyboard layout is known (labels may change then).
  function onLayout(fn) { if (typeof fn === 'function') { layoutFns.push(fn); if (layout) { try { fn(); } catch (e) {} } } }
  // Character a printing key gives on this keyboard, '' when unknown.
  function printed(c) {
    if (!/^(Key[A-Z]|Digit\d|Backquote|Minus|Equal|BracketLeft|BracketRight|Backslash|Semicolon|Quote|Comma|Period|Slash|IntlBackslash)$/.test(c)) return '';
    var k = '';
    try { if (layout) k = layout.get(c) || ''; } catch (e) {}
    if (!k) k = seen()[c] || '';
    return k && k !== ' ' ? k.toUpperCase() : '';
  }
  // Readable name of a stored value as this keyboard shows it: 'KeyQ' -> 'A' on AZERTY ('Q' on QWERTY),
  // 'Digit1' -> '1' (or '&' on AZERTY when the layout is known), 'Numpad3' -> 'Num 3', 't' -> 'T'.
  function label(code) {
    var c = String(code || 'Space');
    if (NAMES[c] && !printed(c)) return NAMES[c];
    var p = printed(c); if (p) return p;
    var m = /^Key([A-Z])$/.exec(c); if (m) return m[1];
    m = /^Digit(\d)$/.exec(c); if (m) return m[1];
    m = /^Numpad(\d)$/.exec(c); if (m) return 'Num ' + m[1];
    if (c.length === 1) return c.toUpperCase();
    return c;
  }
  // True when a key event is the hotkey. A stored 'Space' also takes the space key of any layout.
  function matches(e, value) {
    var hk = String(value || 'Space');
    if (hk.toLowerCase() === 'space') return e.code === 'Space' || e.key === ' ';
    return e.code === hk || e.key === hk || String(e.key).toLowerCase() === hk.toLowerCase();
  }
  // Why a key cannot be the hotkey ('' = it can).
  function refusal(e) {
    if (REFUSED[e.code]) return REFUSED[e.code];
    if (e.ctrlKey || e.altKey || e.metaKey) return 'the Talk page ignores keys held with Ctrl, Alt or Windows';
    return '';
  }
  // Waits for the next key (capture phase, nothing else on the page sees it). onKey(code) for an accepted key,
  // onRefused(event, why) for a refused one (still waiting), onCancel() for Escape or a click elsewhere.
  // Returns a function that stops waiting.
  function capture(onKey, onRefused, onCancel) {
    function stop() {
      document.removeEventListener('keydown', down, true);
      document.removeEventListener('mousedown', away, true);
    }
    function down(e) {
      e.preventDefault(); e.stopPropagation();
      if (MODIFIERS[e.code] || e.repeat) return;
      if (e.code === 'Escape') { stop(); if (onCancel) onCancel(); return; }
      var why = refusal(e);
      if (why) { if (onRefused) onRefused(e, why); return; }
      remember(e.code, e.key);
      stop(); onKey(e.code || e.key);
    }
    function away(e) { if (e.target.closest && e.target.closest('[data-hk-keep]')) return; stop(); if (onCancel) onCancel(); }
    document.addEventListener('keydown', down, true);
    document.addEventListener('mousedown', away, true);
    return stop;
  }
  window.VRHMHotkey = { label: label, matches: matches, refusal: refusal, capture: capture, onLayout: onLayout };
})();
