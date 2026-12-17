/*
 * voice_guard.js - keeps a voice loop from squealing (see docs/voice-ptt.md, Audio loop protection).
 *
 * Operator microphone -> headset speaker -> operator microphone is a loop the browser echo canceller
 * cannot see: it only knows what the PC itself plays. The same holds for Listen (headset microphone ->
 * PC speakers -> headset microphone). Such a loop squeals as soon as a sound comes back louder than it left.
 *
 * VoiceGuard sits on the way out and knows what it sent. It looks for its own recent output in what
 * comes in: the waveforms are compared (whitened cross-correlation, 8 kHz) at every delay up to
 * maxLagMs. Three windows in a row that find the same delay give the delay and the gain of the loop, and
 * the gain is lowered so that the sound always comes back weaker (LOOP_TARGET). New speech never looks
 * like older speech at waveform level, so a voice without a loop is left alone. A steady narrow tone
 * that still builds up gets a notch, and a further gain cut when the notch is not enough.
 *
 * Runs as the AudioWorklet processor 'voice-guard' (options: maxLagMs, agc) and posts {loopDb, gainDb,
 * delayMs, notches, active} when the state changes. In Node the class is exported for the tests.
 * ASCII only.
 */
(function (root) {
  'use strict';

  var FRAME_MS = 20;
  var CORR_HZ = 8000;                  // the comparison runs on a decimated copy
  var WIN = 2048, XN = 4096;           // 256 ms compared with each 2048-sample slice of the past
  var MIN_LAG = 400;                   // 50 ms: shorter is room reverberation, not the loop
  var PEAK_MIN = 9;                    // correlation peak over its background that counts as our own sound
  var SAME_LAG = 24;                   // 3 ms: the windows agree on the delay
  var CONFIRM = 3;                     // windows in a row (128 ms apart) before the gain is touched
  var TAPS = 240;                      // 30 ms of room response around the peak
  var LOOP_TARGET = 0.32;              // the sound comes back at most at -10 dB
  var MIN_GAIN = 0.03;                 // -30 dB
  var HOLD_S = 6, RECOVER_DB_S = 1.5;  // after the last sighting the gain is held, then given back slowly
  var AGC_TARGET = 0.10, AGC_MAX = 4, AGC_SPEECH_MIN = 0.006, AGC_UP_DB_S = 4;
  var LIMIT = 0.7;                     // output peak
  var FFT_N = 1024, HOWL_CHECKS = 6, HOWL_SHARE = 0.75, HOWL_MIN_POWER = 1e-5;   // 6 x 50 ms
  var NOTCH_MAX = 6, NOTCH_S = 15;

  function db(x) { return 20 * Math.log10(Math.max(x, 1e-6)); }

  function Biquad(type, f, q, rate, gainDb) {
    var w = 2 * Math.PI * Math.min(f, rate * 0.45) / rate, cs = Math.cos(w), al = Math.sin(w) / (2 * q), b0, b1, b2, a0 = 1 + al, a1 = -2 * cs, a2 = 1 - al;
    if (type === 'hp') { b0 = (1 + cs) / 2; b1 = -(1 + cs); b2 = b0; }
    else if (type === 'lp') { b0 = (1 - cs) / 2; b1 = 1 - cs; b2 = b0; }
    else { var A = Math.pow(10, gainDb / 40); b0 = 1 + al * A; b1 = -2 * cs; b2 = 1 - al * A; a0 = 1 + al / A; a2 = 1 - al / A; }   // peaking cut
    this.b0 = b0 / a0; this.b1 = b1 / a0; this.b2 = b2 / a0; this.a1 = a1 / a0; this.a2 = a2 / a0;
    this.z1 = 0; this.z2 = 0;
  }
  Biquad.prototype.run = function (x) {
    var y = this.b0 * x + this.z1;
    this.z1 = this.b1 * x - this.a1 * y + this.z2;
    this.z2 = this.b2 * x - this.a2 * y;
    return y;
  };

  function VoiceGuard(rate, opt) {
    opt = opt || {};
    this.rate = rate;
    this.agcOn = !!opt.agc;
    this.dec = Math.max(1, Math.round(rate / CORR_HZ));
    this.crate = rate / this.dec;
    this.frameLen = Math.round(rate * FRAME_MS / 1000);
    this.hp = new Biquad('hp', 120, 0.7, rate);
    this.slices = Math.ceil((opt.maxLagMs || 1600) / 1000 * this.crate / WIN);
    this.ring = XN + (this.slices + 1) * WIN;        // decimated past of both sides
    this.inRing = new Float32Array(this.ring); this.outRing = new Float32Array(this.ring);
    this.inLow = [new Biquad('lp', this.crate * 0.4, 0.54, rate), new Biquad('lp', this.crate * 0.4, 1.31, rate)];
    this.outLow = [new Biquad('lp', this.crate * 0.4, 0.54, rate), new Biquad('lp', this.crate * 0.4, 1.31, rate)];
    this.inPre = 0; this.outPre = 0; this.decPos = 0; this.count = 0;
    this.job = null; this.slice = 0;
    this.mRe = new Float64Array(XN); this.mIm = new Float64Array(XN); this.sRe = new Float64Array(XN); this.sIm = new Float64Array(XN);
    this.frame = 0; this.pos = 0; this.sq = 0;
    this.gain = 1; this.cap = Infinity; this.agc = 1; this.limEnv = 0;
    this.loop = 0; this.lag = 0; this.lastLag = -999; this.sameLag = 0; this.seenAt = -1e9;
    this.notches = [];
    this.fftBuf = new Float32Array(FFT_N); this.fftPos = 0; this.fftSince = 0;
    this.howl = { bin: -9, n: 0, level: 0, at: -1e9 };
    this.howlCut = 1;
  }

  VoiceGuard.prototype.now = function () { return this.frame * FRAME_MS / 1000; };

  // One block of samples, in place allowed.
  VoiceGuard.prototype.process = function (input, output) {
    var want = Math.max(MIN_GAIN, Math.min(this.agc, this.cap)) * this.howlCut;
    var step = (want < this.gain ? 0.004 : 0.0004), i, b;
    for (i = 0; i < input.length; i++) {
      var x = this.hp.run(input[i]);
      this.sq += x * x;
      this.fftBuf[this.fftPos] = x; this.fftPos = (this.fftPos + 1) % FFT_N; this.fftSince++;
      var y = x;
      for (b = 0; b < this.notches.length; b++) y = this.notches[b].f.run(y);
      this.gain += (want - this.gain) * step;
      y *= this.gain;
      var a = Math.abs(y);
      this.limEnv = a > this.limEnv ? a : this.limEnv * 0.9998;
      if (this.limEnv > LIMIT) y *= LIMIT / this.limEnv;
      output[i] = y;
      var li = this.inLow[1].run(this.inLow[0].run(x)), lo = this.outLow[1].run(this.outLow[0].run(y));
      if (++this.decPos >= this.dec) {
        this.decPos = 0;
        var r = this.count % this.ring;
        this.inRing[r] = li - 0.9 * this.inPre; this.outRing[r] = lo - 0.9 * this.outPre;   // pre-emphasis flattens speech
        this.inPre = li; this.outPre = lo; this.count++;
        if (this.count % (WIN / 2) === 0 && !this.job) this.startCheck();
      }
      if (++this.pos >= this.frameLen) this.endFrame();
    }
    if (this.job) this.stepCheck();               // one slice of the past per block: no long block on the audio thread
  };

  VoiceGuard.prototype.endFrame = function () {
    var rms = Math.sqrt(this.sq / this.pos);
    this.sq = 0; this.pos = 0; this.frame++;
    if (this.fftSince >= this.rate * 0.05) { this.fftSince = 0; this.checkHowl(); }
    this.levels(rms);
  };

  // Where, and how loud, does our own output come back? startCheck takes the last window of the input,
  // stepCheck compares it with one slice of the past output, endCheck decides.
  VoiceGuard.prototype.startCheck = function () {
    var i, p = 0, re = this.mRe, im = this.mIm;
    if (this.count < WIN) return;
    re.fill(0); im.fill(0);
    for (i = 0; i < WIN; i++) { var x = this.inRing[(this.count - WIN + i) % this.ring]; re[i] = x; p += x * x; }
    if (p / WIN < 1e-7) { this.lastLag = -999; return; }
    this.job = { at: this.count, power: p, peak: 0, lag: 0, gain: 0 };
    this.slice = 0;
    fft(re, im);
  };

  // Slice k holds the output from (window start - (k+1)*WIN): its valid shifts cover the delays k*WIN .. (k+1)*WIN.
  VoiceGuard.prototype.stepCheck = function () {
    var j = this.job, k = this.slice++, start = j.at - WIN - (k + 1) * WIN, N = XN, i;
    if (k >= this.slices || start < 0) { this.job = null; this.endCheck(j); return; }
    var re = this.sRe, im = this.sIm, p = 0;
    for (i = 0; i < N; i++) { var x = this.outRing[(start + i) % this.ring]; re[i] = x; im[i] = 0; p += x * x; }
    if (p / N < 1e-9) return;
    fft(re, im);
    var w = new Float64Array(N), wi = new Float64Array(N), c = new Float64Array(N), ci = new Float64Array(N);
    var lo = Math.round(N * 250 / this.crate), hi = Math.round(N * 3300 / this.crate);
    for (i = lo; i <= hi; i++) {
      var a = re[i] * this.mRe[i] + im[i] * this.mIm[i], b = im[i] * this.mRe[i] - re[i] * this.mIm[i];
      var m = Math.sqrt(a * a + b * b) + 1e-12;
      w[i] = a / m; wi[i] = b / m; w[N - i] = w[i]; wi[N - i] = -wi[i];
      c[i] = a; ci[i] = b; c[N - i] = a; ci[N - i] = -b;
    }
    ifft(w, wi);
    // shift s in 0..WIN: the window matches the output that starts at start + s, so the delay is (k+1)*WIN - s
    var best = 0, at = 0, sum = 0, s;
    for (s = 0; s <= WIN; s++) { sum += w[s] * w[s]; if (Math.abs(w[s]) > best && (k + 1) * WIN - s >= MIN_LAG) { best = Math.abs(w[s]); at = s; } }
    var peak = best / Math.sqrt(sum / (WIN + 1) + 1e-30);
    if (peak <= j.peak) return;
    j.peak = peak; j.lag = (k + 1) * WIN - at;
    if (peak < PEAK_MIN) return;
    // gain of the way round: least squares at the peak, plus the room response around it that stands out of the background
    ifft(c, ci);
    var pow = 0, bg = 0, e = 0;
    for (i = 0; i < WIN; i++) { x = this.outRing[(start + at + i) % this.ring]; pow += x * x; }
    for (s = 0; s <= WIN; s++) bg += c[s] * c[s];
    bg = bg / (WIN + 1);
    for (s = Math.max(0, at - TAPS); s <= Math.min(WIN, at + 16); s++) if (c[s] * c[s] > 9 * bg) e = Math.max(e, c[s] * c[s]) + (s === at ? 0 : 0.1 * c[s] * c[s]);
    e = Math.max(e, c[at] * c[at]);
    j.gain = Math.sqrt(e) / (pow + 1e-9);
  };

  VoiceGuard.prototype.endCheck = function (j) {
    this.peak = j.peak;
    if (j.peak < PEAK_MIN || !j.gain) { this.lastLag = -999; return; }
    var same = Math.abs(j.lag - this.lastLag) <= SAME_LAG;
    this.sameLag = same ? this.sameLag + 1 : 1;
    this.lastLag = j.lag;
    if (this.sameLag < CONFIRM && !(this.now() - this.seenAt < HOLD_S && Math.abs(j.lag - this.lag) <= SAME_LAG)) return;
    this.loop = (this.now() - this.seenAt < HOLD_S) ? Math.max(j.gain, this.loop * 0.97) : j.gain;
    this.lag = j.lag; this.seenAt = this.now();
    this.cap = Math.max(MIN_GAIN, LOOP_TARGET / this.loop);
  };

  // A tone that stays: notch it; still there with its notch in place: cut the gain.
  VoiceGuard.prototype.checkHowl = function () {
    var N = FFT_N, re = new Float64Array(N), im = new Float64Array(N), i;
    for (i = 0; i < N; i++) re[i] = this.fftBuf[(this.fftPos + i) % N] * (0.5 - 0.5 * Math.cos(2 * Math.PI * i / (N - 1)));
    fft(re, im);
    var total = 0, best = 3, p = new Float64Array(N / 2);
    for (i = 3; i < N / 2; i++) { p[i] = (re[i] * re[i] + im[i] * im[i]) / (N * N / 16); total += p[i]; if (p[i] > p[best]) best = i; }
    var peak = p[best - 1] + p[best] + (p[best + 1] || 0), h = this.howl;
    var tone = p[best] > HOWL_MIN_POWER && peak / total > HOWL_SHARE;
    if (!tone || Math.abs(best - h.bin) > 1 || p[best] < h.level * 0.5) { h.n = tone ? 1 : 0; h.bin = tone ? best : -9; h.level = tone ? p[best] : 0; return; }
    h.level = Math.max(h.level, p[best]);
    if (++h.n < HOWL_CHECKS) return;
    h.n = 0; h.at = this.now();
    var f = best * this.rate / N, near = this.notches.filter(function (q) { return Math.abs(q.hz - f) < 60; })[0];
    if (near) { near.until = this.now() + NOTCH_S; this.howlCut = Math.max(MIN_GAIN, this.howlCut * 0.5); return; }
    if (this.notches.length >= NOTCH_MAX) this.notches.shift();
    this.notches.push({ hz: f, until: this.now() + NOTCH_S, f: new Biquad('cut', f, 8, this.rate, -24) });
  };

  // Slow level control, and the slow way back once nothing has come back for a while.
  VoiceGuard.prototype.levels = function (rms) {
    var dt = FRAME_MS / 1000, now = this.now();
    if (this.agcOn && rms > AGC_SPEECH_MIN && now - this.seenAt > 1) {
      var want = Math.max(1, Math.min(AGC_MAX, AGC_TARGET / rms));
      this.agc *= Math.pow(10, (want > this.agc ? AGC_UP_DB_S : -12 * AGC_UP_DB_S) * dt / 20);
      this.agc = Math.max(1, Math.min(AGC_MAX, this.agc));
    }
    if (rms > AGC_SPEECH_MIN && now - this.seenAt > HOLD_S && this.cap < AGC_MAX) { this.cap *= Math.pow(10, RECOVER_DB_S * dt / 20); this.loop = LOOP_TARGET / this.cap; }
    if (now - this.howl.at > HOLD_S && this.howlCut < 1) this.howlCut = Math.min(1, this.howlCut * Math.pow(10, RECOVER_DB_S * dt / 20));
    if (this.notches.length) this.notches = this.notches.filter(function (q) { return q.until > now; });
  };

  VoiceGuard.prototype.state = function () {
    var now = this.now(), seen = now - this.seenAt < HOLD_S, total = Math.min(1, this.cap) * this.howlCut;
    return { loopDb: seen ? Math.round(db(this.loop)) : null, delayMs: seen ? Math.round(this.lag * 1000 / this.crate) : 0, gainDb: Math.round(db(this.gain)),
             cutDb: Math.round(db(Math.max(total, MIN_GAIN))), notches: this.notches.length, active: total < 0.5 || now - this.howl.at < 2 };
  };

  function ifft(re, im) {          // both halves of the real result, unscaled by FFT size on input
    var n = re.length, i;
    for (i = 0; i < n; i++) im[i] = -im[i];
    fft(re, im);
    for (i = 0; i < n; i++) { re[i] /= n; im[i] /= -n; }
  }

  function fft(re, im) {
    var n = re.length, i, j = 0, len, k, t;
    for (i = 1; i < n; i++) {
      var bit = n >> 1;
      for (; j & bit; bit >>= 1) j ^= bit;
      j ^= bit;
      if (i < j) { t = re[i]; re[i] = re[j]; re[j] = t; t = im[i]; im[i] = im[j]; im[j] = t; }
    }
    for (len = 2; len <= n; len <<= 1) {
      var ang = -2 * Math.PI / len, half = len >> 1;
      for (k = 0; k < half; k++) {
        var wr = Math.cos(ang * k), wi = Math.sin(ang * k);
        for (i = k; i < n; i += len) {
          var xr = re[i + half] * wr - im[i + half] * wi, xi = re[i + half] * wi + im[i + half] * wr;
          re[i + half] = re[i] - xr; im[i + half] = im[i] - xi; re[i] += xr; im[i] += xi;
        }
      }
    }
  }

  if (typeof root.registerProcessor === 'function') {
    var Proc = class extends root.AudioWorkletProcessor {
      constructor(o) {
        super();
        this.guard = new VoiceGuard(root.sampleRate, (o && o.processorOptions) || {});
        this.zero = new Float32Array(128); this.last = ''; this.blocks = 0; this.stop = false;
        this.port.onmessage = (e) => { if (e.data === 'stop') this.stop = true; };
      }
      process(inputs, outputs) {
        var out = outputs[0], inp = inputs[0] && inputs[0][0];
        this.guard.process(inp || this.zero, out[0]);
        for (var c = 1; c < out.length; c++) out[c].set(out[0]);
        if (++this.blocks % 75 === 0) {          // about every 200 ms, only when something changed
          var s = this.guard.state(), t = JSON.stringify(s);
          if (t !== this.last) { this.last = t; this.port.postMessage(s); }
        }
        return !this.stop;
      }
    };
    root.registerProcessor('voice-guard', Proc);
  }
  if (typeof module !== 'undefined' && module.exports) module.exports = { VoiceGuard: VoiceGuard };
}(typeof globalThis !== 'undefined' ? globalThis : this));
