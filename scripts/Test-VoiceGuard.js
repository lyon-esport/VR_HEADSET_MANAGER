/*
 * Simulates the loop "speaker -> room -> microphone" around website/assets/voice_guard.js and checks that the
 * guard stops it, and that it leaves a voice without a loop alone. Run by Test-VoicePtt.ps1 when node is there:
 *   node scripts/Test-VoiceGuard.js website/assets/voice_guard.js
 * Prints one "OK <case>" or "KO <case>" per line. ASCII only.
 */
'use strict';
const { VoiceGuard } = require(require('path').resolve(process.argv[2]));
const R = 48000;
let seed = 7;
const rnd = () => (seed = (seed * 16807) % 2147483647) / 2147483647 - 0.5;

// Speech-like test sound: syllables of a gliding pulse train through three moving formants, with pauses.
function voice(sec) {
  const n = Math.round(sec * R), out = new Float32Array(n);
  let t = 0, phase = 0;
  while (t < n) {
    const len = Math.round((0.12 + Math.abs(rnd()) * 0.3) * R), f0 = 110 + 90 * Math.abs(rnd()), glide = rnd() * 40, hiss = Math.abs(rnd()) < 0.12;
    const form = [300 + 900 * Math.abs(rnd()), 1000 + 2400 * Math.abs(rnd()), 2600 + 1600 * Math.abs(rnd())].map(f => ({ c: 2 * Math.exp(-250 / R) * Math.cos(2 * Math.PI * f / R), d: -Math.exp(-500 / R), a: 0, b: 0 }));
    for (let i = 0; i < len && t + i < n; i++) {
      phase += (f0 + glide * i / len) / R;
      let x = hiss ? rnd() * 0.15 : 0.004 * rnd();
      if (phase >= 1) { phase -= 1; if (!hiss) x += 1; }
      let s = 0;
      form.forEach((r, k) => { const y = x + r.c * r.a + r.d * r.b; r.b = r.a; r.a = y; s += y * [0.05, 0.03, 0.015][k]; });
      out[t + i] = s * Math.sin(Math.PI * i / len);
    }
    t += len + Math.round((Math.abs(rnd()) < 0.1 ? 0.5 : 0.04) * R);
  }
  let p = 0; for (const v of out) p += v * v;
  const g = 0.06 / Math.sqrt(p / n);
  return out.map(v => Math.max(-1, Math.min(1, v * g)));
}
const room = [[0, 1]];
for (let i = 0; i < 60; i++) room.push([Math.floor(Math.abs(rnd()) * 6000), rnd() * Math.exp(-i / 25)]);
const energy = Math.sqrt(room.reduce((s, x) => s + x[1] * x[1], 0));
const small = room.map(([d, a]) => [Math.floor(d / 20), a]);      // a desk: reflections within 6 ms

function run(src, gain, delayMs, guarded, options) {
  const D = Math.round(delayMs * R / 1000), N = src.length + 4 * R, out = new Float32Array(N), G = guarded ? new VoiceGuard(R, options) : null;
  const x = new Float32Array(128), y = new Float32Array(128), states = [];
  for (let i = 0; i + 128 <= N; i += 128) {
    for (let j = 0; j < 128; j++) {
      let e = 0;
      if (gain) for (const [d, a] of room) { const k = i + j - D - d; if (k >= 0) e += out[k] * a / energy; }
      x[j] = Math.max(-1, Math.min(1, (i + j < src.length ? src[i + j] : 0) + rnd() * 0.001 + gain * e));
    }
    if (G) G.process(x, y); else y.set(x);
    out.set(y, i);
    if (G && i % 12800 === 0) states.push(G.state());
  }
  const level = (a, b) => { let s = 0; for (let i = a; i < b; i++) s += out[i] * out[i]; return 10 * Math.log10(s / (b - a) + 1e-12); };
  return { talk: level(R, src.length), tail: level(N - R, N), states };
}
const check = (name, ok, info) => console.log((ok ? 'OK ' : 'KO ') + name + (info ? ' (' + info + ')' : ''));
const src = voice(12), options = { maxLagMs: 3000, agc: true };

const free = run(src, 1.5, 400, false);
check('the simulated loop really squeals without the guard', free.tail > -10, 'tail ' + free.tail.toFixed(0) + ' dB');
for (const [g, d] of [[1, 250], [1.5, 400], [3, 400], [3, 900], [2, 2200]]) {
  const r = run(src, g, d, true, options);
  check('loop gain x' + g + ', ' + d + ' ms: no sustained sound is left', r.tail < -50 && r.talk > -50, 'tail ' + r.tail.toFixed(0) + ' dB, voice ' + r.talk.toFixed(0) + ' dB');
}
const alone = run(src, 0, 400, true, options), raw = run(src, 0, 400, false);
check('a voice without a loop is never lowered', alone.states.every(s => !s.active && s.loopDb === null) && alone.talk > raw.talk - 2, 'voice ' + alone.talk.toFixed(0) + ' dB for ' + raw.talk.toFixed(0) + ' dB in');

// Listen of a headset next to the PC speakers: whatever is said there must not be heard again.
for (const [g, d] of [[0.5, 350], [0.2, 350], [1, 600], [0.5, 1100]]) {
  const r = run(src, g, d, true, { maxLagMs: 1500, cancel: false, near: true }), s = r.states[r.states.length - 1];
  check('listen near the PC x' + g + ', ' + d + ' ms: turned down, also between two sentences', s.cutDb <= -14 && s.delayMs >= 0, s.cutDb + ' dB');
}
const far = run(src, 0, 350, true, { maxLagMs: 1500, cancel: false, near: true });
check('listen of a headset elsewhere is left alone', far.states.every(s => s.cutDb === 0), far.talk.toFixed(0) + ' dB');

// Echo of the operator in a Listen: the reference is what the operator sends, the signal is that echo (room, and
// the noise a voice codec adds) and, from the 9th second, the player speaking over it.
const op = voice(16), player = voice(16);
// The same canceller on the operator microphone (phone call): the reference is what the PC speakers play, a much
// shorter way round (minLagMs 5), and a room that answers within a few ms.
for (const [gain, delay, opt] of [[0.5, 500], [2, 900], [0, 500], [1, 40, 'pc'], [0.6, 15, 'pc']]) {
  const o = opt ? { maxLagMs: 1000, minLagMs: 5, external: true } : { maxLagMs: 3000, external: true };
  const N = op.length, D = Math.round(delay * R / 1000), G = new VoiceGuard(R, o);
  const sig = new Float32Array(N), out = new Float32Array(N), hpOnly = new Float32Array(N), H = new VoiceGuard(R, o);
  for (let i = 0; i < N; i++) {
    let e = 0;
    if (gain) for (const [d, a] of (opt ? small : room)) { const k = i - D - d; if (k >= 0) e += op[k] * a / energy; }
    hpOnly[i] = (i > 9 * R ? player[i] : 0);
    sig[i] = e * gain * (1 + 0.4 * rnd()) + hpOnly[i] + rnd() * 0.0005;
  }
  const silent = new Float32Array(128), clean = new Float32Array(N);
  for (let i = 0; i + 128 <= N; i += 128) {
    G.process(sig.subarray(i, i + 128), out.subarray(i, i + 128), op.subarray(i, i + 128));
    H.process(hpOnly.subarray(i, i + 128), clean.subarray(i, i + 128), silent);
  }
  const level = (x, a, b) => { let s = 0; for (let i = a * R; i < b * R; i++) s += x[i] * x[i]; return 10 * Math.log10(s / ((b - a) * R) + 1e-12); };
  // The canceller passes the sound through until it finds an echo, then delays it by its frames (up to 512 samples):
  // compare at the best alignment.
  let same = -1;
  for (let sh = 0; sh <= 512; sh++) {
    let c = 0, a = 0, b = 0;
    for (let i = 10 * R; i < 15 * R; i++) { c += out[i] * clean[i - sh]; a += out[i] * out[i]; b += clean[i - sh] * clean[i - sh]; }
    same = Math.max(same, c / Math.sqrt(a * b));
  }
  const label = opt ? 'operator microphone hears the PC x' : 'listen echo x';
  if (gain) check(label + gain + ', ' + delay + ' ms: cancelled', level(out, 4, 8.5) < level(sig, 4, 8.5) - 15, level(sig, 4, 8.5).toFixed(0) + ' dB -> ' + level(out, 4, 8.5).toFixed(0) + ' dB');
  check(label + gain + ', ' + delay + ' ms: the ' + (opt ? 'operator' : 'player') + ' stays', same > (gain > 1 ? 0.7 : 0.9), 'likeness ' + same.toFixed(2));
}

// Headset next to the operator: several headsets play the voice, one of them comes back into the microphone. The search
// (voice_near.js) must lower that one only, and the voice must not come back much afterwards.
const Near = require(require('path').join(require('path').dirname(require('path').resolve(process.argv[2])), 'voice_near.js'));
for (const [label, ids, back] of [
  ['one headset', [10], { 10: 0.6 }], ['second of three', [3, 5, 10], { 5: 0.8 }], ['last of eight', [1, 2, 3, 4, 5, 6, 7, 8], { 8: 0.7 }],
  ['one of forty', Array.from({ length: 40 }, (_, i) => i + 1), { 27: 0.7 }], ['two of six', [1, 2, 3, 4, 5, 6], { 2: 0.7, 5: 0.5 }], ['nobody near', [1, 2, 3, 4], {}]
]) {
  const S = 30, src = voice(S), N = src.length, G = new VoiceGuard(R, options), out = new Float32Array(N), inp = new Float32Array(128);
  const red = {}, hold = {}, queue = [];
  let now = 0, lows = {};
  const near = Near.create({ ids: ids, send: (list, level, ms) => queue.push([now + 60, list, level, ms]) });      // 60 ms to the headset
  const level = id => red[id] === undefined ? 0 : Math.min(0, now <= hold[id] ? red[id] : red[id] + (now - hold[id]) * 0.002);
  const cur = {};
  for (let i = 0; i + 128 <= N; i += 128) {
    now = i / R * 1000;
    while (queue.length && queue[0][0] <= now) { const [, list, l, ms] = queue.shift(); for (const id of list) { red[id] = l; hold[id] = now + ms; } }
    for (let j = 0; j < 128; j++) inp[j] = src[i + j] + rnd() * 0.0003;
    for (const id in back) {
      const D = Math.round((340 + id * 3) * R / 1000), g = back[id] * Math.pow(10, level(id) / 20);
      for (let j = 0; j < 128; j++) for (const [d, a] of room) { const k = i + j - D - d; if (k >= 0) inp[j] += out[k] * a / energy * g; }
    }
    G.process(inp, out.subarray(i, i + 128));
    if (i % (128 * 75) === 0) near.offer(G.state(), now);
    if (now > S * 500) for (const id of ids) lows[id] = (lows[id] || 0) + level(id) * 128 / (N / 2);
  }
  const guilty = Object.keys(back).map(Number), bad = ids.filter(id => guilty.indexOf(id) < 0 && lows[id] < -3);
  const low = guilty.map(id => Math.round(lows[id]));
  check('near headset, ' + label + ': only the right one is lowered', bad.length === 0 && low.every(x => x < -8), 'lowered by ' + (low.join(' and ') || 0) + ' dB, others ' + Math.round(Math.min(0, ...ids.filter(i => guilty.indexOf(i) < 0).map(i => lows[i]))) + ' dB');
}
