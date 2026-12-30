// "See it in VR" from the report: one tap enters immersive VR and opens the inside view directly.
// The station is over at that point (the report is on the screen), so nothing of it runs here:
// no session, no timer, no microphone. Closing the view, or leaving VR in any way, ends here and
// the page shows the report again.
//
// Pure logic: no DOM, no three.js. Everything from the page comes in through `deps`, so this file
// runs in node tests with small fakes (tools/station_tests/inside_view.test.mjs).

/** Same optional features as the station's own Enter VR button. */
export const INSIDE_VR_SESSION = { optionalFeatures: ['local-floor', 'bounded-floor', 'hand-tracking', 'layers'] };

/** Why a session could not start, from the error the browser gave: a text key of INSIDE_TEXT. */
export function vrRefusalKey(err) {
  const name = String((err && err.name) || '');
  if (name === 'NotSupportedError') return 'vrNotSupported';
  return 'vrRefused';               // NotAllowedError, SecurityError, InvalidStateError, anything else
}

/**
 * deps:
 *   xr()                  -> navigator.xr (or nothing)
 *   canStart()            -> true when the page can show the view now (offer, scene, not already in VR)
 *   bindSession(session)  -> Promise: gives the session to the renderer (renderer.xr.setSession)
 *   waitPose(session)     -> Promise: resolves when the head pose is known (the view is placed from it)
 *   prepare()             hide the station's in-world panels and stop its sound, before the session shows
 *   restore()             undo prepare()
 *   openView()            -> Promise<boolean>: opens the in-world view
 *   closeView()           closes it (safe when it is not open)
 *   onReturn()            the report is the screen again
 *   onState(state, key)   'idle' | 'starting' | 'open', and a text key when something went wrong
 *   sessionInit           optional: overrides INSIDE_VR_SESSION
 */
export function createInsideVrEntry(deps) {
  const d = deps;
  let state = 'idle';               // idle | starting | open
  let session = null, run = 0, prepared = false, onEnd = null;

  const emit = (key) => { try { if (d.onState) d.onState(state, key || ''); } catch (e) {} };
  const set = (s, key) => { state = s; emit(key); };

  function cleanup(key) {
    const ses = session; session = null; run++;
    if (ses && onEnd) { try { ses.removeEventListener('end', onEnd); } catch (e) {} }
    onEnd = null;
    try { d.closeView(); } catch (e) {}
    if (prepared) { prepared = false; try { d.restore(); } catch (e) {} }
    set('idle', key);
    try { if (d.onReturn) d.onReturn(); } catch (e) {}
  }

  /** Ends the session if one is live; the clean-up runs from its 'end' event (or at once without one). */
  function leave(key) {
    const ses = session;
    if (!ses) { if (state !== 'idle') cleanup(key); return; }
    if (key) {                                           // keep the reason: the 'end' event carries none
      const was = onEnd;
      try { ses.removeEventListener('end', was); } catch (e) {}
      onEnd = () => cleanup(key);
      ses.addEventListener('end', onEnd);
    }
    try { Promise.resolve(ses.end()).catch(() => { if (session === ses) cleanup(key); }); }
    catch (e) { if (session === ses) cleanup(key); }
  }

  /**
   * Call it straight from the tap: the browser gives an immersive session only inside a user action,
   * so requestSession is called before anything is awaited.
   * Resolves to 'open' | 'busy' | 'unavailable' | 'refused' | 'failed' | 'ended'.
   */
  function enter() {
    if (state !== 'idle') return Promise.resolve('busy');
    let xr = null, ok = false;
    try { xr = d.xr(); } catch (e) {}
    try { ok = !!d.canStart(); } catch (e) {}
    if (!xr || typeof xr.requestSession !== 'function' || !ok) { emit('vrFailed'); return Promise.resolve('unavailable'); }
    let asked;
    try { asked = xr.requestSession('immersive-vr', d.sessionInit || INSIDE_VR_SESSION); }
    catch (e) { emit(vrRefusalKey(e)); return Promise.resolve('refused'); }
    const my = ++run;
    set('starting');
    return Promise.resolve(asked).then(async (ses) => {
      if (my !== run) { try { ses.end(); } catch (e) {} return 'ended'; }
      session = ses;
      onEnd = () => cleanup('');
      ses.addEventListener('end', onEnd);
      try {
        prepared = true; d.prepare();
        await d.bindSession(ses);
        if (my !== run) return 'ended';
        await d.waitPose(ses);
        if (my !== run) return 'ended';
        const opened = await d.openView();
        if (my !== run) { try { d.closeView(); } catch (e) {} return 'ended'; }
        if (!opened) { leave('vrFailed'); return 'failed'; }
      } catch (e) {
        try { console.warn('[inside] VR entry:', e); } catch (x) {}
        if (my === run) leave('vrFailed');
        return 'failed';
      }
      set('open');
      return 'open';
    }, (e) => {
      if (my === run) { run++; set('idle', vrRefusalKey(e)); }
      return 'refused';
    });
  }

  /** The student closed the view inside VR: leave VR too, back to the report. */
  function viewClosed() { if (state === 'open' && session) leave(''); }

  return { enter, viewClosed, leave: () => leave(''),
           get state() { return state; }, get active() { return state !== 'idle'; } };
}
