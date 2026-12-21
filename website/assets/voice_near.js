/*
 * voice_near.js - finds the headset that sends the voice of the operator back into their microphone (it is next to
 * them) and lowers the voice on that headset only. See docs/talk-technical.md, Audio loop protection.
 *
 * The loop guard (voice_guard.js) says how loud the voice comes back. With several headsets, half of the
 * suspects is lowered for a moment: the loop gets weaker or not, and the search goes on in the right half. The
 * one found is lowered as far as needed; the headset gives the level back by itself, slowly, and the next
 * sighting lowers it again. Every headset has its own delay: it tells two near headsets apart, and a headset found
 * before is recognized by it without a new search.
 *
 * VRHMNear.create({ids, send(ids, db, holdMs), log}) -> {offer(state, nowMs), reset()}. No timer, no DOM: also
 * runs in Node for the tests. ASCII only.
 */
(function (root) {
  'use strict';
  var LOUD_DB = -20;        // a voice that comes back louder than this is worth acting on
  var AIM_DB = -28;         // where the one found is brought to
  var PROBE_DB = -24, PROBE_HOLD_MS = 4000, HOLD_MS = 15000, MAX_DB = -36, STEP_DB = -24, MIN_DB = -8;
  var SAME_MS = 4;          // the same headset comes back at the same delay
  var DROP_DB = 8;          // a probe that lowers the loop by this much has the headset in it
  var SETTLE_MS = 900;      // way of the voice to the headset and back, plus the window compared
  var CHECKS = 7;           // checks with sound (128 ms each) that decide
  var KNOWN_MS = 120000;

  function create(o) {
    var c = { known: [], probe: null, suspects: null, seen: null, base: 0, delay: 0 };

    function note(s, now) {           // checks and hits since the mark
      if (!c.seen) c.seen = { checks: s.checks, hits: s.hits, at: now };
      return { checks: s.checks - c.seen.checks, hits: s.hits - c.seen.hits };
    }
    function mark(s, now) { c.seen = { checks: s.checks, hits: s.hits, at: now }; }
    function start(ids, s, now) {
      c.probe = ids; c.settled = false; c.startAt = now;
      o.send(ids, PROBE_DB, PROBE_HOLD_MS); mark(s, now);
    }
    function found(id, s, now) {
      var k = c.known.filter(function (x) { return x.id === id; })[0];
      if (!k) { k = { id: id, db: 0 }; c.known.push(k); }
      if (now - (k.at || 0) > HOLD_MS) k.db = Math.min(0, (k.db || 0) + (now - (k.at || now) - HOLD_MS) * 0.002);   // what the headset gave back
      k.db = Math.round(Math.max(MAX_DB, Math.min(MIN_DB, k.db + Math.max(STEP_DB, AIM_DB - c.base))));
      k.at = now; k.delay = c.delay; k.heard = c.base;
      o.send([id], k.db, HOLD_MS);
      if (o.log) o.log(id, k.db);
      c.probe = null; c.suspects = null; c.waitTo = now + SETTLE_MS; c.seen = null;
    }
    function split() {
      var ids = c.suspects;
      return ids.slice(0, Math.ceil(ids.length / 2));
    }

    return {
      // state: what the guard posts; call it several times per second while the operator talks
      offer: function (s, now) {
        if (!s || !o.ids.length) return;
        c.known = c.known.filter(function (k) { return now - k.at < KNOWN_MS; });
        if (c.waitTo && now < c.waitTo) return;
        c.waitTo = 0;
        var n = note(s, now);
        if (!c.probe) {
          if (n.hits < 2) { if (n.checks > 8) mark(s, now); return; }
          if (s.hitDb <= LOUD_DB) { mark(s, now); return; }
          c.base = s.hitDb; c.delay = s.delayMs;
          if (o.ids.length === 1) { found(o.ids[0], s, now); return; }
          // Found before: it gives its level back, or came closer. Lowered just now without effect: the wrong one.
          var again = c.known.filter(function (k) { return Math.abs(k.delay - c.delay) <= SAME_MS && o.ids.indexOf(k.id) >= 0; })[0];
          var useless = again && now - again.at < 4000 && s.hitDb > again.heard - 4;
          if (again && !useless) { found(again.id, s, now); return; }
          if (again) { o.send([again.id], 0, 0); c.known.splice(c.known.indexOf(again), 1); }
          var low = c.known.filter(function (k) { return now - k.at < HOLD_MS; }).map(function (k) { return k.id; });
          c.suspects = o.ids.filter(function (i) { return low.indexOf(i) < 0; });
          if (!c.suspects.length) { mark(s, now); return; }
          if (c.suspects.length === 1) { found(c.suspects[0], s, now); return; }
          start(split(), s, now);
          return;
        }
        if (now - c.startAt > PROBE_HOLD_MS - 500) {            // nobody spoke: no answer, start again later
          o.send(c.probe, 0, 0); c.probe = null; c.suspects = null; mark(s, now); return;
        }
        if (!c.settled) { if (now - c.startAt >= SETTLE_MS) { c.settled = true; mark(s, now); } return; }
        // The same loop at the same level: not one of these. Not heard any more (another one may be): one of these.
        var still = n.hits > 0 && s.hitDb > c.base - DROP_DB && Math.abs(s.delayMs - c.delay) <= SAME_MS;
        if (!still && n.checks < CHECKS) return;
        var inside = !still, probe = c.probe;
        var left = inside ? probe : c.suspects.filter(function (i) { return probe.indexOf(i) < 0; });
        var release = inside ? (left.length > 1 ? probe : []) : probe;
        if (left.length === 1) { if (release.length) o.send(release, 0, 0); found(left[0], s, now); return; }
        if (!left.length) { o.send(probe, 0, 0); c.probe = null; c.suspects = null; mark(s, now); return; }
        c.suspects = left;
        var next = split(), free = release.filter(function (i) { return next.indexOf(i) < 0; });
        if (free.length) o.send(free, 0, 0);
        start(next, s, now);
      },
      known: function () { return c.known.slice(); }
    };
  }
  root.VRHMNear = { create: create };
  if (typeof module !== 'undefined' && module.exports) module.exports = root.VRHMNear;
})(typeof globalThis !== 'undefined' ? globalThis : this);
