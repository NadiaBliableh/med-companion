// Where the station page may send its requests. Pure, no DOM, testable in Node.
//
// The page is opened from links (?api=..., ?bodyurl=...). A link is not trusted: an address taken
// from it is used only when it is the page's own origin or a development host on this machine.
// Anything else is dropped, so a crafted link to the real page cannot send a password or a token
// to another server.

/** Hosts a developer's own machine answers on (10.0.2.2 = the host as seen by the Android emulator). */
export const DEV_HOSTS = Object.freeze(['localhost', '127.0.0.1', '10.0.2.2']);

function httpUrl(text, base) {
  if (typeof text !== 'string' || !text.trim()) return null;
  let u;
  try { u = base ? new URL(text.trim(), base) : new URL(text.trim()); } catch (e) { return null; }
  return (u.protocol === 'http:' || u.protocol === 'https:') ? u : null;
}

/**
 * The API origin for this page from the ?api= parameter.
 * "" = same origin as the page (relative paths). An origin (no path, no trailing slash) only for
 * a development host. Every other value is ignored.
 */
export function resolveApiBase(param, pageOrigin) {
  const u = httpUrl(param, null);                 // must be absolute: no base to resolve against
  if (!u) return '';
  if (u.origin === pageOrigin) return '';
  return DEV_HOSTS.includes(u.hostname) ? u.origin : '';
}

/**
 * The ?bodyurl= override for the body viewer frame, or null when it may not be used.
 * Allowed: the page's own origin (a relative address counts) or a development host.
 */
export function trustedViewerUrl(param, pageOrigin) {
  const u = httpUrl(param, pageOrigin);
  if (!u) return null;
  return (u.origin === pageOrigin || DEV_HOSTS.includes(u.hostname)) ? u.href : null;
}
