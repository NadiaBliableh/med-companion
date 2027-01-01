/**
 * Plays the patient's (or the examiner's) voice through Web Audio and tells
 * where the sound is NOW on the audio clock (AudioContext.currentTime). The
 * lips ask that position on every frame, so they cannot drift from the sound.
 *
 * Several decoded sounds are scheduled one after another on the same clock
 * (joined recorded answers, with a pause between them).
 *
 * No page objects here: the AudioContext and the node to connect to are given,
 * so the node tests use a fake context.
 */

const MAX_LATENCY_S = 0.25;
const LEAD_IN_S = 0.06;          // first sound starts this long after play()

/** Time between the audio clock and the loudspeaker, in seconds (0 if unknown). */
export function outputDelay(ctx) {
  const d = (Number(ctx.baseLatency) || 0) + (Number(ctx.outputLatency) || 0);
  return d > 0 ? Math.min(MAX_LATENCY_S, d) : 0;
}

/** Decodes a sound file (MP3 or WAV bytes). Works with the old callback form too. */
export function decodeSound(ctx, arrayBuffer) {
  return new Promise((ok, no) => {
    let settled = false;
    const done = (b) => { if (!settled) { settled = true; ok(b); } };
    const fail = (e) => { if (!settled) { settled = true; no(e || new Error('cannot decode the sound')); } };
    try {
      const p = ctx.decodeAudioData(arrayBuffer, done, fail);
      if (p && typeof p.then === 'function') p.then(done, fail);
    } catch (e) { fail(e); }
  });
}

/**
 * @param ctx     AudioContext
 * @param output  the node the sounds are connected to (analyser -> speakers)
 */
export function createVoicePlayer(ctx, output) {
  let current = null;

  /**
   * @param {AudioBuffer[]} buffers
   * @param {{startsMs?: number[], rate?: number}} [opts]
   *        startsMs: where each sound starts in the reply (default: one after
   *        another, no pause). rate: 1 = normal, 0.5 = half speed (test page).
   * @return the playing reply: position(), done, stop()
   */
  function play(buffers, opts = {}) {
    stop();
    const rate = opts.rate > 0 ? opts.rate : 1;
    const startsMs = opts.startsMs || [];
    let t = 0;
    const starts = buffers.map((b, i) => {
      const at = startsMs[i] != null ? startsMs[i] : t;
      t = at + b.duration * 1000;
      return at;
    });
    const totalMs = t;
    const delay = outputDelay(ctx);
    const startAt = ctx.currentTime + LEAD_IN_S;
    const sources = [];
    let finish, over = false, ended = false;
    const done = new Promise((res) => { finish = res; });
    const end = (byItself) => {
      if (over) return;
      over = true; ended = byItself;
      for (const s of sources) {
        s.onended = null;
        if (!byItself) { try { s.stop(); } catch (e) {} }
        try { s.disconnect(); } catch (e) {}
      }
      if (current === reply) current = null;
      finish(byItself);
    };
    buffers.forEach((b, i) => {
      const s = ctx.createBufferSource();
      s.buffer = b;
      if (rate !== 1) s.playbackRate.value = rate;
      s.connect(output);
      s.start(startAt + starts[i] / 1000 / rate);
      sources.push(s);
    });
    const reply = {
      startsMs: starts, totalMs, rate, delayMs: delay * 1000,
      /** Position in the reply that is HEARD now, in ms (negative before the start). */
      position: () => (ctx.currentTime - startAt - delay) * 1000 * rate,
      /** Resolves true when the last sound ended by itself, false when stopped. */
      done,
      get over() { return over; },
      get ended() { return ended; },
      stop: () => end(false),
    };
    current = reply;
    if (sources.length) sources[sources.length - 1].onended = () => end(true);
    else end(true);                                  // nothing to play
    return reply;
  }

  function stop() { if (current) current.stop(); }

  return { play, stop, get current() { return current; } };
}
