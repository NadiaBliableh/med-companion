// صفحة المختبر نفسها في Chrome حقيقي (headless): الدرسان من أولهما لآخرهما، الإجابات الصحيحة
// والخاطئة، الرجوع والاستئناف، الرسائل، فشل التحميل، اللغتان، المقاسات، وتقليل الحركة.
// التشغيل من مجلد mobile:  node --test test/lab/lab_page_test.mjs
// CHROME=<path> لمتصفح في مكان آخر. LAB_SHOTS=<dir> يحفظ صورًا للمراجعة بالعين.
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { createServer } from 'node:http';
import { tmpdir } from 'node:os';
import { extname, join } from 'node:path';
import { after, before, describe, test } from 'node:test';
import { setTimeout as wait } from 'node:timers/promises';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('../../web/break_it_lab/', import.meta.url));
const chrome = [process.env.CHROME, 'C:/Program Files/Google/Chrome/Application/chrome.exe',
  '/usr/bin/google-chrome', '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome']
  .find((p) => p && existsSync(p));
const lesson = (name) => JSON.parse(readFileSync(join(root, `${name}.json`), 'utf8'));
const LESSONS = { conduction: lesson('conduction'), 'ecg-basics': lesson('ecg-basics') };

let server, browser, profile, origin, debug;

before(async () => {
  if (!chrome) return;
  const types = { '.html': 'text/html', '.js': 'text/javascript', '.json': 'application/json' };
  server = createServer((req, res) => {
    const path = new URL(req.url, 'http://x').pathname.slice(1) || 'index.html';
    if (path === 'parent.html') {
      res.setHeader('content-type', 'text/html');
      return res.end('<script>got=[];addEventListener("message",e=>got.push(e.data))</script><iframe id=f src="index.html?lesson=conduction"></iframe>');
    }
    if (!/^[\w-]+\.(html|js|json)$/.test(path) || !existsSync(join(root, path))) {
      res.writeHead(404, { 'content-type': 'application/json' }); // كما يرد FastAPI
      return res.end('{"detail":"Not Found"}');
    }
    res.setHeader('content-type', types[extname(path)]);
    res.end(readFileSync(join(root, path)));
  });
  await new Promise((ok) => server.listen(0, '127.0.0.1', ok));
  origin = `http://127.0.0.1:${server.address().port}`;
  profile = mkdtempSync(join(tmpdir(), 'lab-page-'));
  browser = spawn(chrome, ['--headless=new', '--remote-debugging-port=0', `--user-data-dir=${profile}`,
    '--no-first-run', '--disable-gpu', '--disable-extensions', '--disable-background-timer-throttling',
    '--disable-renderer-backgrounding', '--disable-backgrounding-occluded-windows', 'about:blank'], { stdio: 'ignore' });
  const file = join(profile, 'DevToolsActivePort');
  for (let i = 0; i < 100 && !existsSync(file); i++) await wait(100);
  await wait(100);
  debug = `http://127.0.0.1:${readFileSync(file, 'utf8').split('\n')[0]}`;
});

after(async () => {
  server?.closeAllConnections();
  server?.close();
  if (browser) {
    const gone = new Promise((ok) => browser.once('exit', ok));
    browser.kill();
    await gone;
    await wait(500);
    try { rmSync(profile, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 }); } catch { /* مجلد مؤقت */ }
  }
});

async function newWindow() {
  const { webSocketDebuggerUrl } = await (await fetch(`${debug}/json/version`)).json();
  const socket = new WebSocket(webSocketDebuggerUrl);
  await new Promise((ok, no) => { socket.onopen = ok; socket.onerror = no; });
  const reply = new Promise((ok) => { socket.onmessage = (e) => ok(JSON.parse(e.data)); });
  socket.send(JSON.stringify({ id: 1, method: 'Target.createTarget', params: { url: 'about:blank', newWindow: true } }));
  const { result } = await reply;
  socket.close();
  return result.targetId;
}

async function open(query, { width = 1133, height = 744, reduced = false, page = 'index.html' } = {}) {
  // نافذة لكل اختبار: Chrome يوقف الرسم في كل تبويب غير الظاهر، والاختبارات تعمل معًا
  const id = await newWindow();
  const socket = new WebSocket(`${debug.replace('http', 'ws')}/devtools/page/${id}`);
  await new Promise((ok, no) => { socket.onopen = ok; socket.onerror = no; });
  let seq = 0;
  const waiting = new Map(), errors = [];
  socket.onmessage = (e) => {
    const m = JSON.parse(e.data);
    if (m.method === 'Runtime.exceptionThrown') errors.push(m.params.exceptionDetails.exception?.description ?? m.params.exceptionDetails.text);
    if (m.id) { waiting.get(m.id)(m); waiting.delete(m.id); }
  };
  const call = (method, params = {}) => new Promise((ok, no) => {
    waiting.set(++seq, (m) => (m.error ? no(Error(m.error.message)) : ok(m.result)));
    socket.send(JSON.stringify({ id: seq, method, params }));
  });
  const run = async (expression) => {
    const r = await call('Runtime.evaluate', { expression, returnByValue: true, awaitPromise: true });
    if (r.exceptionDetails) throw Error(r.exceptionDetails.exception?.description ?? r.exceptionDetails.text);
    return r.result.value;
  };
  const until = async (expression, what = expression) => {
    for (let i = 0; i < 150; i++) {
      if (await run(expression).catch(() => false)) return;
      await wait(40);
    }
    assert.fail(`never happened: ${what}`);
  };
  await call('Runtime.enable');
  await call('Page.enable');
  await call('Emulation.setDeviceMetricsOverride', { width, height, deviceScaleFactor: 1, mobile: width < 840 });
  if (reduced) await call('Emulation.setEmulatedMedia', { features: [{ name: 'prefers-reduced-motion', value: 'reduce' }] });
  // قناة الـWebView: نص JSON كما يصل إلى التطبيق
  await call('Page.addScriptToEvaluateOnNewDocument', { source: 'window.out=[];window.LabBridge={postMessage:m=>out.push(m)}' });
  await call('Page.navigate', { url: `${origin}/${page}?${new URLSearchParams(query)}` });
  const p = {
    call, run, until, errors,
    out: async (type) => (await run('out')).map((m) => JSON.parse(m)).filter((m) => !type || m.type === type),
    ready: () => until("out.some(m=>JSON.parse(m).type==='lab.ready')", 'lab.ready'),
    canNext: () => run("!document.getElementById('next').disabled"),
    next: () => run("document.getElementById('next').click()"),
    back: () => run("document.getElementById('back').click()"),
    text: () => run("document.getElementById('body').innerText"),
    count: () => run("document.getElementById('pn').textContent"),
    press: (label) => run(`(()=>{const b=[...document.querySelectorAll('#body button')].filter(b=>b.textContent===${JSON.stringify(label)}&&!b.disabled).pop();if(!b)throw Error('no button '+${JSON.stringify(label)});b.click()})()`),
    part: (name) => run(`document.querySelector('.pt[data-p=${name}]').dispatchEvent(new MouseEvent('click',{bubbles:true}))`),
    // الانتظار الحقيقي طويل (حتى 12 ثانية): نقدّم المحاكاة نفسها ثم ننتظر إطارًا
    pass: async () => { await run('__lab.warp(16)'); await until("!document.getElementById('next').disabled", 'the wait ends'); },
    shot: async (name) => {
      if (!process.env.LAB_SHOTS) return;
      const { data } = await call('Page.captureScreenshot', { format: 'png' });
      writeFileSync(join(process.env.LAB_SHOTS, `${name}.png`), Buffer.from(data, 'base64'));
    },
    close: async () => { socket.close(); await fetch(`${debug}/json/close/${id}`); },
  };
  return p;
}

/** يحل خطوة واحدة. right=false: إجابة خاطئة أولًا حيث يمكن. */
async function solve(p, s, right, nextEcg = 'Next ECG') {
  if (s.type === 'watch') {
    assert.equal(await p.canNext(), false, `${s.id}: must wait first`);
    await p.pass();
    assert.ok((await p.text()).includes(s.why));
  } else if (s.type === 'find') {
    assert.equal(await p.canNext(), false);
    if (!right) {
      const wrong = s.target === 'sa' ? 'av' : 'sa';
      await p.part(wrong);
      assert.match(await p.text(), /That is the (SA|AV) node\. Try again\./);
      await p.part(wrong);
      assert.ok((await p.text()).includes(s.hint), 'the second miss shows the hint');
      assert.equal(await p.canNext(), false);
    }
    await p.part(s.target);
    assert.ok((await p.text()).includes(s.why));
  } else if (s.type === 'predict') {
    await p.press(s.options[right ? s.answer : (s.answer + 1) % s.options.length]);
    assert.ok(!(await p.text()).includes(s.why), 'no answer before the experiment');
    await p.press(s.action);
    assert.ok((await p.text()).includes(s.wait));
    assert.ok(!(await p.text()).includes(s.why), 'the reason comes after the wait');
    assert.equal(await p.canNext(), false);
    await p.pass();
    const text = await p.text();
    assert.ok(text.includes(s.why));
    assert.ok(text.includes(right ? 'Your prediction was right.' : 'Now you have seen it:'));
  } else if (s.type === 'challenge') {
    for (let i = 0; i < s.rounds.length; i++) {
      const r = s.rounds[i];
      assert.equal(await p.run("getComputedStyle(document.getElementById('hide')).display"), 'flex', 'the heart is hidden');
      assert.equal(await p.run("document.getElementById('rate').style.visibility"), 'hidden');
      await p.press(s.options[right ? r.answer : (r.answer + 1) % s.options.length]);
      const text = await p.text();
      assert.ok(text.includes(r.why));
      assert.ok(text.includes(right ? 'Correct.' : 'Not this one.'));
      if (i < s.rounds.length - 1) await p.press(nextEcg);
    }
  } else if (s.type === 'free') {
    for (const t of s.tools ?? []) await p.press(t.label);
  }
  assert.equal(await p.canNext(), true, `${s.id}: solved, so Next is open`);
}

async function walk(p, d, right, nextEcg) {
  for (let i = 0; i < d.steps.length; i++) {
    assert.equal(await p.count(), `${i + 1} / ${d.steps.length}`);
    await solve(p, d.steps[i], right, nextEcg);
    await p.next();
  }
}

describe('lab page', { skip: !chrome && 'Chrome not found', concurrency: 4, timeout: 90000 }, () => {
  for (const [name, d] of Object.entries(LESSONS)) {
    for (const right of [true, false]) {
      test(`${name}: start to finish with ${right ? 'right' : 'wrong'} answers`, async () => {
        const p = await open({ lesson: name });
        await p.ready();
        await walk(p, d, right);
        assert.deepEqual((await p.out('lab.step')).map((m) => m.payload), d.steps.map((s, i) => ({ id: s.id, index: i, total: d.steps.length })));
        assert.deepEqual((await p.out('lab.ready')).map((m) => m.payload), [{ id: d.id, version: d.version }]);
        const [done, ...more] = await p.out('lab.completed');
        assert.equal(more.length, 0);
        assert.equal(done.source, 'break-it-lab');
        assert.equal(done.payload.id, d.id);
        assert.deepEqual(done.payload.predictions, Object.fromEntries(d.steps.filter((s) => s.type === 'predict').map((s) => [s.id, right])));
        assert.deepEqual(done.payload.challenge, d.steps.find((s) => s.type === 'challenge').rounds.map(() => right));
        const text = await p.text();
        assert.match(text, /This is not graded\./);
        assert.match(text, /Not medically reviewed yet/);
        for (const s of d.sources) assert.ok(text.includes(s.title));
        assert.deepEqual(p.errors, []);
        await p.close();
      });
    }
  }

  test('back and next: a finished step stays open, an unfinished one does not', async () => {
    const p = await open({ lesson: 'ecg-basics' });
    await p.ready();
    assert.equal(await p.run("document.getElementById('back').style.visibility"), 'hidden');
    await p.pass();
    await p.next();
    assert.equal(await p.count(), '2 / 10');
    assert.equal(await p.canNext(), false);
    await p.back();
    assert.equal(await p.count(), '1 / 10');
    assert.equal(await p.canNext(), true, 'no need to wait again');
    await p.next();
    assert.equal(await p.canNext(), false, 'step 2 was never solved');
    assert.deepEqual(p.errors, []);
    await p.close();
  });

  test('resume: ?step opens there, earlier steps are open, bad values are clamped; step.open works', async () => {
    const p = await open({ lesson: 'conduction', step: '5' });
    await p.ready();
    assert.equal(await p.count(), '6 / 10');
    assert.equal(await p.canNext(), false);
    await p.back();
    assert.equal(await p.canNext(), true);
    await p.run("postMessage({target:'break-it-lab',type:'step.open',payload:{index:8}},'*')");
    await p.until("document.getElementById('pn').textContent==='9 / 10'");
    await p.run("postMessage({target:'someone-else',type:'step.open',payload:{index:1}},'*')");
    await wait(100);
    assert.equal(await p.count(), '9 / 10');
    await p.close();
    for (const [step, shown] of [['99', '10 / 10'], ['-3', '1 / 10'], ['x', '1 / 10']]) {
      const q = await open({ lesson: 'conduction', step });
      await q.ready();
      assert.equal(await q.count(), shown);
      await q.close();
    }
  });

  test('leaving the challenge halfway keeps the earlier result', async () => {
    const p = await open({ lesson: 'ecg-basics', step: '7' });
    await p.ready();
    await solve(p, LESSONS['ecg-basics'].steps[7], true);
    await p.next();
    await p.back();
    await p.next();
    await p.next();
    await p.next();
    assert.deepEqual((await p.out('lab.completed'))[0].payload.challenge, [true, true, true, true]);
    await p.close();
  });

  test('messages reach the parent page as objects', async () => {
    const p = await open({}, { page: 'parent.html' });
    await p.until("got.some(m=>m.type==='lab.ready')");
    const got = await p.run('got');
    assert.deepEqual(got.map((m) => [m.source, m.type]), [['break-it-lab', 'lab.step'], ['break-it-lab', 'lab.ready']]);
    await p.close();
  });

  test('load failure: a missing lesson reports lab.error, in the app language', async () => {
    for (const [lang, text] of [['en', 'The lesson could not load.'], ['ar', 'تعذّر تحميل الدرس.']]) {
      const p = await open({ lesson: 'no-such-lesson', lang });
      await p.until("out.some(m=>JSON.parse(m).type==='lab.error')");
      assert.deepEqual((await p.out()).map((m) => [m.type, m.payload]), [['lab.error', { reason: 'data' }]]);
      assert.equal(await p.text(), text);
      await p.close();
    }
  });

  test('Arabic: buttons in Arabic, lesson content in English', async () => {
    const d = LESSONS['ecg-basics'];
    const p = await open({ lesson: 'ecg-basics', lang: 'ar' });
    await p.ready();
    const label = (id) => p.run(`document.getElementById('${id}').textContent`);
    assert.equal(await label('next'), 'التالي');
    assert.equal(await label('slow'), 'سرعة عادية');
    assert.equal(await label('ttl'), d.title);
    await walk(p, d, true, 'التخطيط التالي');
    assert.equal(await label('next'), 'إنهاء');
    assert.equal(await label('back'), 'رجوع');
    assert.doesNotMatch(await p.text(), /[\u0600-\u06FF]/);
    await p.run('__lab.go(8)');
    assert.ok((await p.text()).includes('إصلاح'));
    await p.close();
  });

  for (const [width, height] of [[375, 812], [744, 1133], [1133, 744]]) {
    test(`${width} wide: nothing sticks out, every button is big enough`, async () => {
      for (const [name, d] of Object.entries(LESSONS)) {
        const p = await open({ lesson: name, lang: width === 744 ? 'ar' : 'en' }, { width, height });
        await p.ready();
        for (let i = 0; i < d.steps.length; i++) {
          const s = d.steps[i];
          await p.run(`__lab.go(${i})`);
          if (s.type !== 'challenge') await solve(p, s, true);
          const bad = await p.run(`(()=>{const W=document.documentElement.clientWidth,o=[];if(document.documentElement.scrollWidth>W)o.push('page '+document.documentElement.scrollWidth);
            for(const e of document.querySelectorAll('button,h1,p,li,canvas,#svg')){const r=e.getBoundingClientRect();if(!r.width||getComputedStyle(e).visibility==='hidden')continue;
              if(r.left<-.5||r.right>W+.5)o.push('out '+e.tagName+' '+e.textContent.slice(0,30));if(e.scrollWidth>e.clientWidth+1&&e.tagName!=='CANVAS'&&e.clientWidth)o.push('cut '+e.textContent.slice(0,30));
              if(e.tagName==='BUTTON'&&r.height<43.9)o.push('small '+e.textContent)}return o})()`);
          assert.deepEqual(bad, [], `${name} ${s.id}`);
          const reach = await p.run("(()=>{const n=document.getElementById('next');n.scrollIntoView();const r=n.getBoundingClientRect();return r.bottom<=innerHeight+1&&r.top>=0})()");
          assert.ok(reach, `${name} ${s.id}: Next can be reached`);
          await p.run('scrollTo(0,0)');
          if (['pr', 'st', 't-wave', 'rate', 'qrs', 'challenge', 'cut', 'summary'].includes(s.id)) await p.shot(`${width}-${name}-${s.id}`);
        }
        assert.deepEqual(p.errors, []);
        await p.close();
      }
    });
  }

  test('on a phone the ECG stays on screen while the student waits', async () => {
    const hidden = [];
    for (const [name, d] of Object.entries(LESSONS)) {
      const p = await open({ lesson: name }, { width: 375, height: 667 });
      await p.ready();
      for (const [i, s] of d.steps.entries()) {
        if (s.type !== 'predict') continue;
        await p.run(`__lab.go(${i})`);
        await p.press(s.options[0]);
        await p.press(s.action);
        await wait(100);
        const r = await p.run("(()=>{const r=ecg.getBoundingClientRect(),w=document.querySelector('.waitb').getBoundingClientRect();return [Math.round(r.top),Math.round(r.bottom),Math.round(w.bottom),innerHeight]})()");
        if (r[0] < 0 || r[2] > r[3]) hidden.push(`${name} ${s.id} ${r}`);
        await p.shot(`wait-${name}-${s.id}`);
      }
      await p.close();
    }
    assert.deepEqual(hidden, []);
  });

  for (const how of ['system setting', 'app parameter']) {
    test(`reduced motion (${how}): the trace is written in place, nothing pulses or flickers`, async () => {
      const app = how === 'app parameter';
      const p = await open({ lesson: 'conduction', ...(app ? { motion: 'reduce' } : {}) }, { reduced: !app });
      await p.ready();
      const seen = await p.run(`(async()=>{const r=new Set(),dash=new Set(),fills=new Set(),f=()=>new Promise(requestAnimationFrame);
        for(let i=0;i<90;i++){await f();r.add(sa.getAttribute('r'));r.add(av.getAttribute('r'));dash.add(s1.style.strokeDasharray)}
        __lab.H.atria='af';__lab.H.nextP=1e9;await f();await f();for(let i=0;i<20;i++){await f();fills.add(ra.getAttribute('fill'))}
        return {r:[...r].sort(),dash:[...dash],fills:fills.size}})()`);
      assert.deepEqual(seen.r, ['10', '12']);
      assert.deepEqual(seen.dash, ['none']);
      assert.equal(seen.fills, 1, 'fibrillating atria do not flicker');
      // عمود بعيد عن القلم لا يتغيّر بين إطارين: التخطيط لا ينزلق
      const still = await p.run(`(async()=>{const c=ecg,x=c.getContext('2d'),f=()=>new Promise(requestAnimationFrame);
        const mm=Math.max(3.4,c.clientWidth/190),W=c.clientWidth/(25*mm);await f();const pen=__lab.H.t%W/W*c.width,at=Math.round(pen>c.width/2?20:c.width*.65);
        const take=()=>x.getImageData(at,0,Math.round(c.width*.25),c.height).data.join();const a=take();for(let i=0;i<8;i++)await f();return a===take()})()`);
      assert.equal(still, true);
      await p.shot(`reduced-${app ? 'app' : 'system'}`);
      assert.deepEqual(p.errors, []);
      await p.close();
    });
  }

  test('with normal motion the trace slides and the node pulses', async () => {
    const p = await open({ lesson: 'conduction' });
    await p.ready();
    const seen = await p.run(`(async()=>{const r=new Set(),f=()=>new Promise(requestAnimationFrame);__lab.H.nextP=__lab.H.t+.1;
      for(let i=0;i<40;i++){await f();r.add(sa.getAttribute('r'))}return r.size})()`);
    assert.ok(seen > 2);
    await p.close();
  });

  test('the drawn line matches the numbers in the text', async () => {
    const p = await open({ lesson: 'ecg-basics' });
    await p.ready();
    const measure = async (step, action) => {
      await p.run(`__lab.go(${step})`);
      if (action) {
        await p.press(LESSONS['ecg-basics'].steps[step].options[0]);
        await p.press(action);
        await p.run('__lab.warp(12)');
      }
      return p.run(`(()=>{const q=__lab.H.q.map(b=>b.t),e=q[q.length-1],P=__lab.H.p.filter(t=>t<e).pop();return {pr:+(e-P).toFixed(3),rr:+(e-q[q.length-2]).toFixed(3)}})()`);
    };
    assert.deepEqual(await measure(1), { pr: 0.16, rr: 0.8 }); // 4 small boxes, 4 large boxes = 75 a minute
    assert.deepEqual(await measure(2, 'Slow the AV node'), { pr: 0.32, rr: 0.8 }); // 8 small boxes
    assert.deepEqual(await measure(6, 'Slow the SA node to 50'), { pr: 0.16, rr: 1.2 }); // 6 large boxes
    assert.equal(Math.round(60 / 43 / 0.2), 7); // challenge, round 1
    await p.close();
  });

  test('an experiment started in the middle of a beat does not drop its QRS', async () => {
    const p = await open({ lesson: 'ecg-basics', step: '2' });
    await p.ready();
    await p.press('The gap gets longer');
    const orphans = await p.run(`(()=>{const H=__lab.H;while(H.wait===null)__lab.warp(.02);
      [...document.querySelectorAll('#body button')].find(b=>b.textContent==='Slow the AV node').click();__lab.warp(6);
      return H.p.filter(p=>p<H.t-.4&&!H.q.some(q=>q.t>p&&q.t-p<.34)).length})()`);
    assert.equal(orphans, 0);
    await p.close();
  });
});
