// اختبارات mobile/web/patient_station/lib/request-guards.mjs والتوصيل في index.html.
//
// التشغيل (من جذر المستودع):
//   node --test tools/station_tests/auscultation.test.mjs tools/station_tests/request_guards.test.mjs tools/station_tests/station_modes.test.mjs

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

import { createPending, createLatest } from '../../mobile/web/patient_station/lib/request-guards.mjs';

const STATION_HTML = readFileSync(fileURLToPath(
  new URL('../../mobile/web/patient_station/index.html', import.meta.url)), 'utf8');

function deferred() {
  let resolve, reject;
  const promise = new Promise((a, b) => { resolve = a; reject = b; });
  return { promise, resolve, reject };
}

test('pending: settle waits for every request, failed ones too', async () => {
  const p = createPending();
  const a = deferred(), b = deferred();
  p.track(a.promise); p.track(b.promise);
  assert.equal(p.size, 2);
  let done = false;
  const s = p.settle().then(() => { done = true; });
  a.resolve('ok'); await null; await null;
  assert.equal(done, false);                                       // b لسّا جارٍ
  b.reject(new Error('net')); await s;
  assert.equal(done, true);
  assert.equal(p.size, 0);
  await p.settle();                                                 // لا شيء جارٍ: ينتهي فورًا
});

// انحدار: ردّا /panel يصلان بعكس الترتيب ⇒ الأقدم لا يغطّي الأحدث.
test('latest: an older panel response that arrives last is ignored', async () => {
  const latest = createLatest();
  let shown = null;
  async function loadPanel(fetchPanel) {                            // نفس منطق loadPanel في الصفحة
    const seq = latest.next();
    const tabs = await fetchPanel();
    if (!latest.isLatest(seq)) return;
    shown = tabs;
  }
  const before = deferred(), after = deferred();
  const first = loadPanel(() => before.promise);                    // قبل طلب ECG
  const second = loadPanel(() => after.promise);                    // بعد طلب ECG
  after.resolve({ ecg_12_lead: 'ready' }); await second;
  before.resolve({ ecg_12_lead: 'not_requested' }); await first;
  assert.deepEqual(shown, { ecg_12_lead: 'ready' });
});

test('station page: loadPanel applies only the latest response', () => {
  assert.match(STATION_HTML, /const seq = _panelLatest\.next\(\);/);
  assert.match(STATION_HTML, /if \(!_panelLatest\.isLatest\(seq\)\) return;[\s\S]{0,40}\n\s*panelTabs = tabs;/);
});
