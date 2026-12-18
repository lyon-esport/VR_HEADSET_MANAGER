// hotkey.js - the talk hotkey (config.json PTT.hotkey), shared by the config page and the Talk page.
// The value is a KeyboardEvent.code ('Space', 'F9', 'KeyT', 'Numpad0'...). Older values typed by hand
// ('Space', 't', 'F9') still match. No modifiers: the Talk page ignores keys held with Ctrl, Alt or Meta.
// window.VRHMHotkey = { label(code), matches(event, value), refusal(event), capture(onKey, onCancel) }.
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

  // Readable name of a stored value: 'KeyT' -> 'T', 'Digit1' -> '1', 'Numpad3' -> 'Num 3', 't' -> 'T'.
  function label(code) {
    var c = String(code || 'Space');
    if (NAMES[c]) return NAMES[c];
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
      stop(); onKey(e.code || e.key);
    }
    function away(e) { if (e.target.closest && e.target.closest('[data-hk-keep]')) return; stop(); if (onCancel) onCancel(); }
    document.addEventListener('keydown', down, true);
    document.addEventListener('mousedown', away, true);
    return stop;
  }
  window.VRHMHotkey = { label: label, matches: matches, refusal: refusal, capture: capture };
})();
