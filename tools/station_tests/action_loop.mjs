// تكرار تسلسل أفعال المحطة على خادم محلي (قاعدة الاختبار فقط) والتأكد أن كل فعل
// انسجّل: كل ردّ 200، وكل فعل ظاهر في توقيت التقرير. أي شيء غير ذلك = فشل بصوت عالٍ
// (رقم الحالة ونصّ الردّ)، لا سطر ضائع في السجل.
//
// كُتب بعد تشغيلة لقطات شاشة ضاع فيها طلب ECG: سكربت اللقطات كان يطبع رقم الحالة
// فقط ولا يفحصه، فمرّ الفشل بصمت.
//
// التشغيل (خادم محلي على med_companion_test، والتوكن من متغيّر بيئة فقط، لا ملف):
//   STATION_API=http://127.0.0.1:8011 STATION_TOKEN=... CASE_ID=34 node tools/station_tests/action_loop.mjs 30
// الحالة لازم تكون STEMI (ecg_12_lead و aspirin_300).

const API = (process.env.STATION_API || 'http://127.0.0.1:8011') + '/osce/sessions';
const TOKEN = process.env.STATION_TOKEN;
const CASE_ID = Number(process.env.CASE_ID || 34);
const RUNS = Number(process.argv[2] || 20);
if (!TOKEN) { console.error('STATION_TOKEN is required (a test-DB station token)'); process.exit(2); }

const H = { Authorization: 'Bearer ' + TOKEN, 'Content-Type': 'application/json' };
const STEPS = [
  ['protocol', { action: 'hand_hygiene' }, 'hand_hygiene'],
  ['auscultation', { site: 'mitral', seconds: 3 }, 'mitral'],
  ['actions', { kind: 'finding', key: 'ecg_12_lead' }, 'ecg_12_lead'],
  ['actions', { kind: 'intervention', key: 'aspirin_300' }, 'aspirin_300'],
];

async function post(url, body) {
  const r = await fetch(url, { method: 'POST', headers: H, body: JSON.stringify(body) });
  return { status: r.status, text: await r.text() };
}

let failed = 0;
for (let i = 1; i <= RUNS; i++) {
  const problems = [];
  const s = await post(API, { case_id: CASE_ID, mode: 'exam' });
  if (s.status !== 200) { console.error(`run ${i}: create session -> ${s.status} ${s.text.slice(0, 200)}`); failed++; continue; }
  const sid = JSON.parse(s.text).session_id;
  for (const [path, body] of STEPS) {
    const r = await post(`${API}/${sid}/${path}`, body);
    if (r.status !== 200) problems.push(`${path} ${JSON.stringify(body)} -> ${r.status} ${r.text.slice(0, 200)}`);
  }
  const sub = await post(`${API}/${sid}/submit`, {});
  if (sub.status !== 200) problems.push(`submit -> ${sub.status} ${sub.text.slice(0, 200)}`);
  const rep = await (await fetch(`${API}/${sid}/report`, { headers: H })).json();
  const keys = new Set((rep.timeline || []).map(t => t.key));
  for (const [, , key] of STEPS) if (!keys.has(key)) problems.push(`not in report timeline: ${key}`);
  if (problems.length) { failed++; console.error(`run ${i} (session ${sid}) FAILED:\n  ` + problems.join('\n  ')); }
  else console.log(`run ${i} (session ${sid}) ok`);
}
console.log(`${RUNS - failed}/${RUNS} runs recorded every action`);
process.exit(failed ? 1 : 0);
