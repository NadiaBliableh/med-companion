// اختبارات mobile/web/patient_station/lib/xr-init.mjs والتوصيل في index.html وui-web.css.
//
// التشغيل (من جذر المستودع):
//   node --test tools/station_tests/xr_init.test.mjs

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

import { immersiveVrSupported, createOnceInit } from '../../mobile/web/patient_station/lib/xr-init.mjs';

const read = (rel) => readFileSync(fileURLToPath(
  new URL('../../mobile/web/patient_station/' + rel, import.meta.url)), 'utf8');
const STATION_HTML = read('index.html');
const STATION_CSS = read('ui-web.css');

// ---------------------------------------------------------------- immersiveVrSupported
test('VR support: no navigator / no xr / no isSessionSupported => false', async () => {
  assert.equal(await immersiveVrSupported(undefined), false);
  assert.equal(await immersiveVrSupported({}), false);
  assert.equal(await immersiveVrSupported({ xr: {} }), false);
});

test('VR support: follows isSessionSupported("immersive-vr")', async () => {
  const asked = [];
  const nav = (answer) => ({ xr: { isSessionSupported: async (m) => { asked.push(m); return answer; } } });
  assert.equal(await immersiveVrSupported(nav(true)), true);       // Quest
  assert.equal(await immersiveVrSupported(nav(false)), false);     // متصفّح بلا نظّارة
  assert.deepEqual(asked, ['immersive-vr', 'immersive-vr']);
});

test('VR support: a throwing or rejecting check => false (never throws)', async () => {
  assert.equal(await immersiveVrSupported({ xr: { isSessionSupported: () => { throw new Error('x'); } } }), false);
  assert.equal(await immersiveVrSupported({ xr: { isSessionSupported: () => Promise.reject(new Error('x')) } }), false);
  assert.equal(await immersiveVrSupported({ xr: { isSessionSupported: async () => 'yes' } }), false);
});

// ---------------------------------------------------------------- createOnceInit
test('once: build and after run a single time, even when called together', async () => {
  let builds = 0, afters = 0;
  const init = createOnceInit({
    build: async () => { builds++; await null; return { n: builds }; },
    after: async (ctx) => { afters++; assert.equal(ctx.n, 1); },
  });
  const [a, b] = await Promise.all([init(), init()]);
  assert.equal(await init(), true);
  assert.deepEqual([a, b, builds, afters, init.state], [true, true, 1, 1, 'built']);
});

test('once: an error AFTER the build never rebuilds (no second monitor / VR button)', async () => {
  let builds = 0, afters = 0, reported = 0, rolledBack = 0;
  const init = createOnceInit({
    build: () => { builds++; return {}; },
    rollback: () => { rolledBack++; },
    after: () => { afters++; throw new Error('initDevGui failed'); },
    onAfterError: () => { reported++; },
  });
  assert.equal(await init(), true);
  assert.equal(await init(), true);
  assert.equal(await init(), true);
  assert.deepEqual([builds, afters, reported, rolledBack, init.state], [1, 1, 1, 0, 'built']);
});

test('once: a failed build rolls back and may be tried again', async () => {
  let builds = 0, rolledBack = 0, afters = 0;
  const init = createOnceInit({
    build: () => { builds++; if (builds === 1) throw new Error('HTMLMesh failed'); return {}; },
    rollback: () => { rolledBack++; throw new Error('rollback must not escape'); },
    after: () => { afters++; },
  });
  assert.equal(await init(), false);
  assert.equal(init.state, 'idle');
  assert.equal(await init(), true);
  assert.deepEqual([builds, rolledBack, afters, init.state], [2, 1, 1, 'built']);
});

// ---------------------------------------------------------------- التوصيل في الصفحة
test('station: initMonitor goes through createOnceInit; initXR has its own guard', () => {
  assert.match(STATION_HTML, /import \{ immersiveVrSupported, createOnceInit \} from "\.\/lib\/xr-init\.mjs";/);
  assert.match(STATION_HTML, /const _monitorInit = createOnceInit\(\{/);
  assert.doesNotMatch(STATION_HTML, /_monitorInited\s*=\s*false/);   // لا إعادة ضبط الحارس بعد البناء
  const xr = STATION_HTML.slice(STATION_HTML.indexOf('async function initXR('));
  assert.match(xr.slice(0, 200), /if \(_xrInitStarted\) return;\s+_xrInitStarted = true;/);
});

test('station: the Enter VR button is appended only when immersive-vr is supported', () => {
  const xr = STATION_HTML.slice(STATION_HTML.indexOf('async function initXR('));
  const body = xr.slice(0, xr.indexOf('_xrDolly = new THREE.Group()'));
  const gate = body.indexOf('immersiveVrSupported().then(ok =>');
  assert.ok(gate > 0, 'support check exists');
  // كل appendChild(btn) داخل فرع ok فقط
  const appends = [...body.matchAll(/appendChild\(btn\)/g)].map(m => m.index);
  assert.ok(appends.length >= 1);
  for (const i of appends) assert.ok(i > gate, 'button appended only after the support check');
  assert.match(body.slice(gate, gate + 260), /if \(!ok\) \{[^}]*return; \}/);
});

test('station: phone-landscape sheet has a handle, starts collapsed, keeps overlays', () => {
  assert.match(STATION_HTML, /<button id="panelHandle" type="button" aria-expanded="false"/);
  assert.match(STATION_HTML, /setPanelSheet\(false\);\s+\/\/ الجوال أفقيًا: الدرج مطويّ عند بدء الحالة/);
  const mq = STATION_CSS.slice(STATION_CSS.indexOf('@media (orientation: landscape) and (max-height: 500px) {'));
  assert.ok(mq.length > 0, 'short-landscape media query exists');
  assert.doesNotMatch(mq.slice(0, mq.indexOf('{')), /pointer|hover/);   // يطابق المحاكي وWebView بفأرة
  assert.match(mq, /env\(safe-area-inset-bottom\)/);
  assert.match(mq, /:not\(#caseArea\):not\(#caseLoading\)/);           // المكتبة والتحميل لا يُطويان
  // مفتوحًا: ≤ 58% (المشهد يبقى الأكبر) ولا يصل أبدًا لزرّ X أعلى الشاشة
  assert.match(mq, /max-height: min\(58%, calc\(100% - 64px - env\(safe-area-inset-top\)\)\);/);
  assert.match(STATION_CSS, /^#panelHandle \{ display: none; \}/m);     // خارج العرض القصير: لا مقبض
});
