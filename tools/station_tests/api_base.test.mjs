// The station page takes its API address and the body viewer address only from trusted places
// (lib/api-base.mjs). A crafted link must not move the sign-in request to another server.
//
// Run (from the repo root):
//   node --test tools/station_tests/api_base.test.mjs

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

import { resolveApiBase, trustedViewerUrl, DEV_HOSTS } from '../../mobile/web/patient_station/lib/api-base.mjs';

const PAGE = 'https://medcompanion.example';
const STATION_HTML = readFileSync(
  fileURLToPath(new URL('../../mobile/web/patient_station/index.html', import.meta.url)), 'utf8');

test('another server in ?api= is ignored', () => {
  assert.equal(resolveApiBase('https://attacker.example', PAGE), '');
  assert.equal(resolveApiBase('https://attacker.example/auth', PAGE), '');
  assert.equal(resolveApiBase('https://medcompanion.example.attacker.example', PAGE), '');
  assert.equal(resolveApiBase('https://localhost.attacker.example', PAGE), '');
  assert.equal(resolveApiBase('https://127.0.0.1@attacker.example', PAGE), '');
  assert.equal(resolveApiBase('http://192.168.1.20:8001', PAGE), '');
});

test('the page\'s own origin means relative paths', () => {
  assert.equal(resolveApiBase(PAGE, PAGE), '');
  assert.equal(resolveApiBase(PAGE + '/', PAGE), '');
  assert.equal(resolveApiBase(PAGE + '/station/', PAGE), '');
});

test('missing or empty ?api= means relative paths', () => {
  for (const v of [null, undefined, '', '   ']) assert.equal(resolveApiBase(v, PAGE), '');
});

test('development hosts give the origin without a trailing slash or a path', () => {
  assert.deepEqual([...DEV_HOSTS], ['localhost', '127.0.0.1', '10.0.2.2']);
  assert.equal(resolveApiBase('http://127.0.0.1:8001/', PAGE), 'http://127.0.0.1:8001');
  assert.equal(resolveApiBase('http://localhost:8001', PAGE), 'http://localhost:8001');
  assert.equal(resolveApiBase('http://10.0.2.2:8001', PAGE), 'http://10.0.2.2:8001');
  assert.equal(resolveApiBase('http://localhost:8001/some/path?x=1', PAGE), 'http://localhost:8001');
});

test('values that are not an absolute http(s) address are ignored', () => {
  for (const v of ['javascript:alert(1)', '//evil.example', 'ftp://x', 'not a url', '/auth', 'data:text/html,x',
                   'ws://localhost:8001']) {
    assert.equal(resolveApiBase(v, PAGE), '', v);
  }
});

test('?bodyurl= is used only for the same origin or a development host', () => {
  assert.equal(trustedViewerUrl('https://evil.example/body/', PAGE), null);
  assert.equal(trustedViewerUrl('//evil.example/body/', PAGE), null);
  assert.equal(trustedViewerUrl('javascript:alert(1)', PAGE), null);
  assert.equal(trustedViewerUrl('data:text/html,<b>x</b>', PAGE), null);
  assert.equal(trustedViewerUrl(null, PAGE), null);
  assert.equal(trustedViewerUrl('', PAGE), null);
  assert.equal(trustedViewerUrl(PAGE + '/body/?mode=case', PAGE), PAGE + '/body/?mode=case');
  assert.equal(trustedViewerUrl('/body/?mode=case', PAGE), PAGE + '/body/?mode=case');
  assert.equal(trustedViewerUrl('http://127.0.0.1:8899/body/', PAGE), 'http://127.0.0.1:8899/body/');
  assert.equal(trustedViewerUrl('http://localhost:8899/x.html', PAGE), 'http://localhost:8899/x.html');
});

test('the station page uses the checked addresses', () => {
  assert.ok(!STATION_HTML.includes(`_params.get('api') || ""`), 'raw ?api= is gone');
  assert.ok(STATION_HTML.includes(`resolveApiBase(_params.get('api'), location.origin)`));
  assert.ok(STATION_HTML.includes(`trustedViewerUrl(_params.get('bodyurl'), location.origin)`));
  // no other place reads the two parameters
  assert.equal(STATION_HTML.split(`_params.get('api')`).length - 1, 1);
  assert.equal(STATION_HTML.split(`_params.get('bodyurl')`).length - 1, 1);
});
