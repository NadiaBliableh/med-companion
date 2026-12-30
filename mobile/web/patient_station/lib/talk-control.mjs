// Student-controlled microphone for the station (patient questions and examiner questions).
// One tap starts recording, a second tap ends it and sends the whole recording. Silence never
// ends a recording: there is no sound-level logic here that starts, stops or sends anything.
// The level value is display only.
//
// Pure logic: no DOM, no network. Everything from the browser comes in through `deps`, so
// the same code runs in the page, in VR and in node --test (tools/station_tests/talk_control.test.mjs).

/** Limits. The server refuses audio above 25 MB (backend/app/osce/router.py, _MAX_AUDIO_BYTES);
 *  maxBytes stays under it. maxMs is the station's own cap, far below the size limit. */
export const TALK_LIMITS = {
  maxMs: 180000,        // 3 minutes: the recording is sent by itself here
  warnMs: 20000,        // warning this long before maxMs
  maxBytes: 24 * 1024 * 1024,
  warnBytes: 22 * 1024 * 1024,
  minMs: 700,           // shorter than this is not sent
  minBytes: 2000,
  tapGapMs: 350,        // a second tap inside this gap is a double tap: ignored
  timesliceMs: 1000,    // recorder hands over data every second (size check, nothing lost)
  tickMs: 200,
};

/** UI texts, gender-neutral. ar is the station's language; en with ?lang=en. */
export const TALK_TEXT = {
  ar: {
    start: 'ابدأ الكلام',
    finish: 'إنهاء وإرسال',
    cancel: 'إلغاء',
    retry: 'إعادة الإرسال',
    sendKept: 'إرسال التسجيل',
    ready: 'جاهز',
    starting: 'يفتح الميكروفون…',
    recording: 'يسجّل',
    sending: 'يرسل التسجيل…',
    patient: 'المريض يتكلّم',
    held: 'التسجيل محفوظ',
    hintReady: 'ضغطة تبدأ التسجيل، وضغطة ثانية تنهيه وترسله.',
    hintPatient: 'يمكن بدء الكلام الآن: صوت المريض يتوقف.',
    hintSpace: 'مفتاح المسافة يعمل مثل الزر.',
    warn: 'بقي {s} ثانية، ثم يُرسَل التسجيل تلقائيًا.',
    limit: 'وصل التسجيل إلى الحدّ الأقصى، وأُرسل ما سُجّل.',
    tooShort: 'التسجيل قصير جدًا، لم يُرسَل.',
    cancelled: 'أُلغي التسجيل.',
    denied: 'تعذّر الوصول للميكروفون: الإذن مرفوض. يمكن كتابة السؤال.',
    noMic: 'الميكروفون يحتاج HTTPS أو localhost. يمكن كتابة السؤال.',
    recFailed: 'تعذّر بدء التسجيل. يمكن كتابة السؤال.',
    lost: 'انقطع الميكروفون. ما سُجّل محفوظ: إرسال أو إلغاء.',
    lostEmpty: 'انقطع الميكروفون قبل تسجيل شيء.',
    hidden: 'توقف التسجيل لأن الصفحة اختفت. ما سُجّل محفوظ: إرسال أو إلغاء.',
    leftVr: 'توقف التسجيل عند الخروج من VR. ما سُجّل محفوظ: إرسال أو إلغاء.',
    ended: 'انتهت المحطة، وأُلغي التسجيل.',
    sendFailed: 'تعذّر الإرسال. التسجيل محفوظ: إعادة الإرسال أو إلغاء.',
    notHeard: 'لم يُسمع كلام واضح في التسجيل. يمكن المحاولة مرة أخرى.',
    tooLarge: 'التسجيل أكبر من الحدّ المسموح.',
    vrGrip: 'زر القبضة أو الزناد على هذا الزر',
  },
  en: {
    start: 'Start talking',
    finish: 'Finish and send',
    cancel: 'Cancel',
    retry: 'Send again',
    sendKept: 'Send recording',
    ready: 'Ready',
    starting: 'Opening the microphone…',
    recording: 'Recording',
    sending: 'Sending the recording…',
    patient: 'The patient is speaking',
    held: 'Recording kept',
    hintReady: 'One tap starts recording, a second tap ends it and sends it.',
    hintPatient: 'Talking can start now: the patient\'s voice stops.',
    hintSpace: 'The Space key works like the button.',
    warn: '{s} seconds left, then the recording is sent automatically.',
    limit: 'The recording reached the limit and what was recorded was sent.',
    tooShort: 'The recording is too short and was not sent.',
    cancelled: 'Recording cancelled.',
    denied: 'No access to the microphone: permission denied. Typing still works.',
    noMic: 'The microphone needs HTTPS or localhost. Typing still works.',
    recFailed: 'Recording could not start. Typing still works.',
    lost: 'The microphone was disconnected. What was recorded is kept: send or cancel.',
    lostEmpty: 'The microphone was disconnected before anything was recorded.',
    hidden: 'Recording stopped because the page was hidden. What was recorded is kept: send or cancel.',
    leftVr: 'Recording stopped on leaving VR. What was recorded is kept: send or cancel.',
    ended: 'The station ended and the recording was cancelled.',
    sendFailed: 'Sending failed. The recording is kept: send again or cancel.',
    notHeard: 'No clear speech was heard in the recording. Trying again is possible.',
    tooLarge: 'The recording is larger than the allowed limit.',
    vrGrip: 'Grip button, or the trigger on this button',
  },
};

export function talkLang(search, docLang) {
  let q = '';
  try { q = (new URLSearchParams(search || '').get('lang') || '').toLowerCase(); } catch (e) {}
  if (q === 'en' || q === 'ar') return q;
  return String(docLang || 'ar').toLowerCase().startsWith('en') ? 'en' : 'ar';
}

/** m:ss for the recording timer. */
export function talkClock(ms) {
  const s = Math.max(0, Math.floor((ms || 0) / 1000));
  return Math.floor(s / 60) + ':' + String(s % 60).padStart(2, '0');
}

/** Eight-step level meter as text (also used on the VR panel, which has no canvas of its own). */
export function talkBars(level) {
  const bars = '▁▂▃▄▅▆▇█';
  const i = Math.max(0, Math.min(7, Math.round((level || 0) * 7 / 0.25)));
  return bars[i];
}
export const talkLevelIndex = (level) => Math.max(0, Math.min(7, Math.round((level || 0) * 7 / 0.25)));

/** File extension the server's type check accepts for a recorder mime type (Safari records audio/mp4). */
export function talkFileExt(type) {
  const t = String(type || '').toLowerCase();
  if (t.includes('mp4') || t.includes('m4a') || t.includes('aac')) return 'mp4';
  if (t.includes('ogg')) return 'ogg';
  if (t.includes('wav')) return 'wav';
  return 'webm';
}

/** First recorder type this browser supports ('' = browser default). isSupported is MediaRecorder.isTypeSupported. */
export function pickTalkMime(isSupported) {
  const want = ['audio/webm;codecs=opus', 'audio/webm', 'audio/mp4', 'audio/ogg'];
  for (const m of want) { try { if (isSupported && isSupported(m)) return m; } catch (e) {} }
  return '';
}

/** Should a keydown act as a tap on the talk button? Space only, not a repeat, not while typing,
 *  not with a modifier, and not on a focused button or link (the browser already clicks those). */
export function isTalkKey(ev) {
  if (!ev || ev.repeat || ev.ctrlKey || ev.altKey || ev.metaKey) return false;
  if (!(ev.code === 'Space' || ev.key === ' ' || ev.key === 'Spacebar')) return false;
  const t = ev.target;
  if (t) {
    const tag = String(t.tagName || '').toUpperCase();
    if (tag === 'INPUT' || tag === 'TEXTAREA' || tag === 'SELECT' || tag === 'BUTTON' || tag === 'A') return false;
    if (t.isContentEditable) return false;
  }
  return true;
}

/** VR grip: one press is one tap. Returns a function(pressed) that is true only on the press edge,
 *  so holding or releasing the grip does nothing. */
export function createPressEdge() {
  let was = false;
  return (pressed) => { const edge = !!pressed && !was; was = !!pressed; return edge; };
}

/**
 * What the control shows. view: ready | starting | recording | sending | held | patient.
 * "patient" is the ready state while the patient's voice is playing (a tap still starts).
 * Every state has its own label and icon, so colour is never the only signal.
 */
export function talkView(snap, text, opts) {
  const o = opts || {};
  const t = text || TALK_TEXT.ar;
  const st = snap.state;
  const view = (st === 'ready' && o.patientSpeaking) ? 'patient' : st;
  const out = { view, icon: '🎤', label: t.ready, button: t.start, canTap: true, showCancel: false,
                clock: '', bars: '', hint: t.hintReady, warn: '' };
  if (view === 'patient') { out.icon = '🔊'; out.label = t.patient; out.hint = t.hintPatient; }
  else if (view === 'starting') { out.icon = '…'; out.label = t.starting; out.canTap = false; out.hint = ''; }
  else if (view === 'recording') {
    out.icon = '●'; out.label = t.recording; out.button = t.finish; out.showCancel = true;
    out.clock = talkClock(snap.elapsedMs); out.bars = talkBars(snap.level); out.hint = '';
    if (snap.warning) out.warn = t.warn.replace('{s}', String(Math.max(1, Math.ceil(snap.leftMs / 1000))));
  } else if (view === 'sending') { out.icon = '⏳'; out.label = t.sending; out.button = t.sending; out.canTap = false; out.hint = ''; }
  else if (view === 'held') {
    out.icon = '⏸'; out.label = t.held; out.button = snap.heldWhy === 'sendFailed' ? t.retry : t.sendKept;
    out.showCancel = true; out.clock = talkClock(snap.elapsedMs); out.hint = '';
  }
  return out;
}

/**
 * deps:
 *   getStream(): Promise<MediaStream>      rejects with the getUserMedia error (name NotAllowedError...)
 *   releaseStream(stream)                  called whenever recording ends (the page decides if a call still needs it)
 *   makeRecorder(stream): MediaRecorder    (or a fake with start/stop/state/mimeType/ondataavailable/onstop/onerror)
 *   makeBlob(chunks, type): Blob-like with .size
 *   upload(blob, type, info): Promise<{ok:true} | {ok:false, retry:boolean, msg?:string}>   never throws by contract
 *   beforeStart(): Promise<boolean>        e.g. stop the patient's voice and take the floor; false = not now
 *   afterEnd()                             balance of a true beforeStart (release the floor), exactly once per start
 *   level(): number                        current input level 0..1, display only
 *   onChange(snapshot), onMessage(key, isErr)
 *   now(), setInterval, clearInterval      injectable clock
 *   limits                                 overrides of TALK_LIMITS
 */
export function createTalkControl(deps) {
  const d = deps || {};
  // limits: an object, or a function read at each start (the page's layout file loads late).
  const readLimits = () => Object.assign({}, TALK_LIMITS,
    (typeof d.limits === 'function' ? d.limits() : d.limits) || {});
  let L = readLimits();
  const now = d.now || (() => Date.now());
  const setI = d.setInterval || ((f, ms) => setInterval(f, ms));
  const clearI = d.clearInterval || ((id) => clearInterval(id));

  let state = 'ready';              // ready | starting | recording | sending | held
  let rec = null, stream = null, chunks = [], bytes = 0, t0 = 0, endedAt = 0;
  let timer = null, lastTap = -1e9, warned = false, level = 0;
  let held = null, heldWhy = '';    // {blob, type, ms}
  let floor = false, runId = 0, trackHandler = null, doneRes = null;

  const snapshot = () => {
    const elapsed = state === 'recording' ? now() - t0 : (held ? held.ms : (endedAt ? endedAt - t0 : 0));
    const leftMs = Math.max(0, L.maxMs - elapsed);
    return { state, elapsedMs: elapsed, leftMs, level: state === 'recording' ? level : 0,
             warning: state === 'recording' && warned, bytes, heldWhy, hasKept: !!held };
  };
  const emit = () => { try { if (d.onChange) d.onChange(snapshot()); } catch (e) {} };
  const say = (key, err) => { try { if (d.onMessage) d.onMessage(key, !!err); } catch (e) {} };
  const set = (s) => { state = s; emit(); };

  function endFloor() { if (floor) { floor = false; try { if (d.afterEnd) d.afterEnd(); } catch (e) {} } }
  function stopTimer() { if (timer != null) { clearI(timer); timer = null; } }
  function dropStream() {
    const s = stream; stream = null;
    if (s && trackHandler) {
      try { s.getAudioTracks().forEach(t => t.removeEventListener && t.removeEventListener('ended', trackHandler)); } catch (e) {}
    }
    trackHandler = null;
    if (s) { try { if (d.releaseStream) d.releaseStream(s); } catch (e) {} }
  }

  /** Stops the recorder and returns {blob, type, ms}. The only place a recording is closed. */
  async function closeRecorder() {
    const r = rec; rec = null; stopTimer();
    const ms = now() - t0; endedAt = now();
    if (r) {
      const done = new Promise(res => { doneRes = res; });
      try { if (r.state !== 'inactive') r.stop(); else doneRes(); } catch (e) { doneRes(); }
      // onstop normally arrives after the last dataavailable; the timeout covers a dead recorder.
      await Promise.race([done, new Promise(res => setTimeout(res, 1500))]);
      doneRes = null;
    }
    const type = String((r && r.mimeType) || 'audio/webm').split(';')[0] || 'audio/webm';
    const blob = d.makeBlob ? d.makeBlob(chunks, type) : new Blob(chunks, { type });
    chunks = [];
    dropStream();
    return { blob, type, ms };
  }
  const tooShort = (k) => !k.blob || k.blob.size < L.minBytes || k.ms < L.minMs;

  async function send(k, why) {
    set('sending');
    let res;
    try { res = await d.upload(k.blob, k.type, { ms: k.ms, limit: why === 'limit' }); }
    catch (e) { res = { ok: false, retry: true }; }
    if (res && res.ok) {
      held = null; heldWhy = ''; endedAt = 0; t0 = 0;
      set('ready'); endFloor();
      if (why === 'limit') say('limit');
      return true;
    }
    if (res && res.retry) {                       // same recording stays; the floor is given back meanwhile
      held = k; heldWhy = 'sendFailed'; set('held'); endFloor();
      say(res.msg || 'sendFailed', true);
      return false;
    }
    held = null; heldWhy = ''; endedAt = 0; t0 = 0;
    set('ready'); endFloor();
    if (res && res.msg) say(res.msg, true);
    return false;
  }

  function tick() {
    if (state !== 'recording') return;
    try { level = d.level ? (d.level() || 0) : 0; } catch (e) { level = 0; }
    const el = now() - t0;
    if (!warned && (el >= L.maxMs - L.warnMs || bytes >= L.warnBytes)) warned = true;
    if (el >= L.maxMs || bytes >= L.maxBytes) { finish('limit'); return; }
    emit();
  }

  async function start() {
    if (state !== 'ready') return false;
    const my = ++runId;
    try { L = readLimits(); } catch (e) {}
    warned = false; bytes = 0; chunks = []; level = 0; endedAt = 0; t0 = now();
    set('starting');
    let ok = true;
    try { if (d.beforeStart) ok = await d.beforeStart(); } catch (e) { ok = false; }
    if (my !== runId || state !== 'starting') { if (ok) { floor = true; endFloor(); } return false; }
    if (!ok) { set('ready'); return false; }
    floor = true;
    let s = null;
    try { s = await d.getStream(); }
    catch (e) {
      if (my === runId && state === 'starting') {
        set('ready'); endFloor();
        const n = e && e.name;
        say(n === 'NoMediaDevices' ? 'noMic' : (n === 'NotAllowedError' || n === 'SecurityError' ? 'denied' : 'recFailed'), true);
      }
      return false;
    }
    if (my !== runId || state !== 'starting') {   // cancelled while the permission prompt was open
      try { if (s && d.releaseStream) d.releaseStream(s); } catch (e) {}
      return false;
    }
    if (!s) { set('ready'); endFloor(); say('denied', true); return false; }
    stream = s;
    try { rec = d.makeRecorder(s); }
    catch (e) { rec = null; dropStream(); set('ready'); endFloor(); say('recFailed', true); return false; }
    const r = rec;
    r.ondataavailable = (ev) => {
      if (ev && ev.data && ev.data.size) { chunks.push(ev.data); bytes += ev.data.size; }
    };
    r.onstop = () => { if (doneRes) doneRes(); else if (rec === r) lost(); };   // stopped by the browser, not by us
    r.onerror = () => { if (rec === r) lost(); };
    trackHandler = () => { if (rec === r) lost(); };
    try { s.getAudioTracks().forEach(t => t.addEventListener && t.addEventListener('ended', trackHandler)); } catch (e) {}
    try { r.start(L.timesliceMs); }
    catch (e) { rec = null; dropStream(); set('ready'); endFloor(); say('recFailed', true); return false; }
    t0 = now();
    timer = setI(tick, L.tickMs);
    set('recording');
    return true;
  }

  /** Ends the recording and sends all of it. why: 'tap' | 'limit' | 'timeup'. */
  async function finish(why) {
    if (state !== 'recording') return false;
    state = 'sending'; emit();                    // set before the await: a second call cannot close twice
    const k = await closeRecorder();
    if (tooShort(k)) { endedAt = 0; set('ready'); endFloor(); say('tooShort'); return false; }
    return send(k, why || 'tap');
  }

  /** Stops recording but keeps what was recorded for the student to send or drop (page hidden, left VR, mic lost). */
  async function hold(why) {
    if (state !== 'recording') return false;
    state = 'sending';
    const k = await closeRecorder();
    if (tooShort(k)) { endedAt = 0; set('ready'); endFloor(); say(why === 'lost' ? 'lostEmpty' : 'tooShort'); return false; }
    held = k; heldWhy = why || 'hidden'; set('held'); endFloor();
    say(heldWhy, true);
    return true;
  }
  function lost() { hold('lost'); }

  /** Drops the recording (running, starting or kept). Nothing is sent. */
  async function cancel(why) {
    if (state === 'starting') { runId++; set('ready'); endFloor(); if (why !== 'silent') say(why || 'cancelled'); return true; }
    if (state === 'recording') {
      state = 'sending';
      await closeRecorder();
      held = null; heldWhy = ''; endedAt = 0; set('ready'); endFloor();
      if (why !== 'silent') say(why || 'cancelled');
      return true;
    }
    if (state === 'held') {
      held = null; heldWhy = ''; endedAt = 0; set('ready');
      if (why !== 'silent') say(why || 'cancelled');
      return true;
    }
    return false;
  }

  /** Sends the kept recording again (after a failed upload or a hold). */
  async function retry() {
    if (state !== 'held' || !held) return false;
    const k = held;
    state = 'sending'; emit();
    let ok = true;
    try { if (d.beforeStart) ok = await d.beforeStart({ resend: true }); } catch (e) { ok = false; }
    if (!ok) { set('held'); return false; }
    floor = true;
    return send(k, 'retry');
  }

  /** One tap on the button, the Space key, or the VR trigger/grip. */
  function tap() {
    const t = now();
    if (t - lastTap < L.tapGapMs) return 'ignored';          // double tap
    if (state === 'starting' || state === 'sending') return 'ignored';
    lastTap = t;
    if (state === 'ready') { start(); return 'start'; }
    if (state === 'recording') { finish('tap'); return 'finish'; }
    if (state === 'held') { retry(); return 'retry'; }
    return 'ignored';
  }

  return { tap, start, finish, cancel, hold, retry, snapshot,
           get state() { return state; },
           isBusy: () => state !== 'ready' };
}
