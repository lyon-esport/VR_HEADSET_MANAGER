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
