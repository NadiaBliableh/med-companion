// صفحة مختبر أصوات القلب نفسها في Chrome حقيقي (headless): الدرسان من أولهما لآخرهما بإجابات
// صحيحة وخاطئة، تدريب الأذن، Clear / Realistic ومستوى الصوت، توقّف الصوت (إخفاء الصفحة، تجميدها،
// مغادرتها، أمر التطبيق)، الرسائل، المقاسات واللغتان، والعمل بلا نماذج 3D.
// التشغيل من مجلد mobile:  node --test test/lab/lab_sounds_page_test.mjs
// CHROME=<path> لمتصفح في مكان آخر. LAB_SHOTS=<dir> يحفظ صورًا للمراجعة بالعين.
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { createServer } from 'node:http';
import { tmpdir } from 'node:os';
import { extname, join, normalize } from 'node:path';
import { after, before, describe, test } from 'node:test';
import { setTimeout as wait } from 'node:timers/promises';
import { fileURLToPath } from 'node:url';

const web = fileURLToPath(new URL('../../web/', import.meta.url));
const root = join(web, 'heart_sounds_lab');
// كما يقدّمها الخادم: الصفحة على /lab-sounds/ ونماذجها من /heart/ و /body/.
const ROUTES = { '/lab-sounds/': root, '/heart/': join(web, 'heart_explorer'), '/body/': join(web, 'body_explorer') };
const chrome = [process.env.CHROME, 'C:/Program Files/Google/Chrome/Application/chrome.exe',
  '/usr/bin/google-chrome', '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome']
  .find((p) => p && existsSync(p));
const json = (name) => JSON.parse(readFileSync(join(root, `${name}.json`), 'utf8'));
const LESSONS = { 'heart-sounds': json('heart-sounds'), 'broken-valve': json('broken-valve') };
const EAR = json('ear-training');
const SITES = ['aortic', 'pulmonary', 'erb', 'tricuspid', 'mitral']; // ترتيب الأزرار في الصفحة
const PART = { mitral: 'mitral valve', aortic: 'aortic valve', la: 'left atrium', lv: 'left ventricle', ao: 'aorta' };

let server, browser, profile, origin, debug;

before(async () => {
  if (!chrome) return;
  const types = { '.html': 'text/html', '.js': 'text/javascript', '.json': 'application/json', '.glb': 'model/gltf-binary' };
  server = createServer((req, res) => {
    let path = new URL(req.url, 'http://x').pathname;
    if (path === '/parent.html') { // كما يضعها تطبيق الويب: الصفحة داخل iframe من نفس الأصل
      res.setHeader('content-type', 'text/html');
      return res.end('<script>got=[];addEventListener("message",e=>got.push(e.data))</script><iframe id=f allow="autoplay" src="/lab-sounds/index.html?lesson=heart-sounds"></iframe>');
    }
    // /bare/lab-sounds/: نفس الصفحة على خادم لا يقدّم النماذج (404 لكل ما في /bare/heart و /bare/body)
    if (path.startsWith('/bare/lab-sounds/')) path = path.slice(5);
    const prefix = Object.keys(ROUTES).find((k) => path.startsWith(k));
    const file = prefix && normalize(join(ROUTES[prefix], path.slice(prefix.length) || 'index.html'));
    if (!file || !file.startsWith(normalize(ROUTES[prefix])) || !types[extname(file)] || !existsSync(file)) {
      res.writeHead(404, { 'content-type': 'application/json' }); // كما يرد FastAPI
      return res.end('{"detail":"Not Found"}');
    }
    res.setHeader('content-type', types[extname(file)]);
    res.end(readFileSync(file));
  });
  await new Promise((ok) => server.listen(0, '127.0.0.1', ok));
  origin = `http://127.0.0.1:${server.address().port}`;
  profile = mkdtempSync(join(tmpdir(), 'lab-sounds-page-'));
  browser = spawn(chrome, ['--headless=new', '--remote-debugging-port=0', `--user-data-dir=${profile}`,
    '--no-first-run', '--disable-extensions', '--mute-audio', '--autoplay-policy=no-user-gesture-required',
    '--enable-unsafe-swiftshader', '--ignore-gpu-blocklist', '--use-angle=swiftshader', // WebGL بلا كرت شاشة
    '--disable-background-timer-throttling', '--disable-renderer-backgrounding',
    '--disable-backgrounding-occluded-windows', 'about:blank'], { stdio: 'ignore' });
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

async function open(query, { width = 1133, height = 744, page = 'lab-sounds/index.html', frame = false } = {}) {
  // نافذة لكل اختبار: Chrome يوقف الرسم في كل تبويب غير الظاهر، والاختبارات تعمل معًا
  const id = await newWindow();
  const socket = new WebSocket(`${debug.replace('http', 'ws')}/devtools/page/${id}`);
  await new Promise((ok, no) => { socket.onopen = ok; socket.onerror = no; });
  let seq = 0;
  const waiting = new Map(), errors = [];
  socket.onmessage = (e) => {
    const m = JSON.parse(e.data);
    if (m.method === 'Runtime.exceptionThrown') errors.push(m.params.exceptionDetails.exception?.description ?? m.params.exceptionDetails.text);
    if (m.method === 'Runtime.consoleAPICalled' && m.params.type === 'error') errors.push('console.error: ' + m.params.args.map((a) => a.value ?? a.description).join(' '));
    if (m.id) { waiting.get(m.id)(m); waiting.delete(m.id); }
  };
  const call = (method, params = {}) => new Promise((ok, no) => {
    waiting.set(++seq, (m) => (m.error ? no(Error(m.error.message)) : ok(m.result)));
    socket.send(JSON.stringify({ id: seq, method, params }));
  });
  // frame: الصفحة داخل iframe الأب؛ الأوامر تُنفَّذ داخل الـiframe
  const run = async (expression) => {
    const r = await call('Runtime.evaluate', {
      expression: frame ? `document.getElementById('f').contentWindow.eval(${JSON.stringify(expression)})` : expression,
      returnByValue: true, awaitPromise: true,
    });
    if (r.exceptionDetails) throw Error(r.exceptionDetails.exception?.description ?? r.exceptionDetails.text);
    return r.result.value;
  };
  const until = async (expression, what = expression, tries = 150) => {
    for (let i = 0; i < tries; i++) {
      if (await run(expression).catch(() => false)) return;
      await wait(40);
    }
    assert.fail(`never happened: ${what}`);
  };
  await call('Runtime.enable');
  await call('Page.enable');
  await call('Emulation.setDeviceMetricsOverride', { width, height, deviceScaleFactor: 1, mobile: width < 840 });
  // قناة الـWebView: نص JSON كما يصل إلى التطبيق
  await call('Page.addScriptToEvaluateOnNewDocument', { source: 'window.out=[];window.LabBridge={postMessage:m=>out.push(m)}' });
  await call('Page.navigate', { url: `${origin}/${page}?${new URLSearchParams(query)}` });
  const click = (selector) => run(`(()=>{const e=document.querySelector(${JSON.stringify(selector)});if(!e)throw Error('nothing at '+${JSON.stringify(selector)});e.click()})()`);
  const p = {
    call, run, until, errors, click,
    out: async (type) => (await run('out')).map((m) => JSON.parse(m)).filter((m) => !type || m.type === type),
    ready: () => until("window.__lab&&out.some(m=>JSON.parse(m).type==='lab.ready')", 'lab.ready'),
    canNext: () => run("!document.getElementById('next').disabled"),
    next: () => click('#next'),
    back: () => click('#back'),
    text: () => run("document.getElementById('body').innerText"),
    count: () => run("document.getElementById('pn').textContent"),
    cue: () => run("document.getElementById('cueText').textContent"),
    playing: () => run('__lab.on&&!!__lab.src'),
    press: (label, within = '#body') => run(`(()=>{const b=[...document.querySelectorAll('${within} button')].filter(b=>b.textContent===${JSON.stringify(label)}&&!b.disabled).pop();if(!b)throw Error('no button '+${JSON.stringify(label)});b.click()})()`),
    part: (name) => run(`document.querySelector('.pt[data-p=${name}]').dispatchEvent(new MouseEvent('click',{bubbles:true}))`),
    site: (name) => run(`document.querySelectorAll('#sites .site')[${SITES.indexOf(name)}].click()`),
    /** الصوت يبدأ بضغطة الطالب فقط: زر «تشغيل الصوت أولًا» إن كان الصوت متوقفًا. */
    listen: async () => { if (!(await run('__lab.on'))) await p.press('▶ Play the sound first'); },
    // الانتظار الحقيقي عدة ثوانٍ: نقدّم العدّاد نفسه ثم ننتظر إطارًا
    pass: async () => { await run('__lab.warp(600)'); await until("!document.getElementById('next').disabled", 'the wait ends'); },
    /** هل وصل نموذج القلب 3D ونموذج الصدر؟ (false: المتصفح بلا WebGL أو الخادم بلا نماذج). */
    models: async () => {
      await until("document.body.classList.contains('no3d')||(!!__lab.stage&&document.getElementById('loadHeart').hidden&&document.getElementById('loadChest').hidden)", '3D models or the fallback', 900);
      return run("!document.body.classList.contains('no3d')");
    },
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
async function solve(p, s, right) {
  if (s.type === 'watch') {
    assert.equal(await p.canNext(), false, `${s.id}: must listen first`);
    await p.listen();
    assert.equal(await p.cue(), s.wait);
    assert.ok(!(await p.text()).includes(s.why));
    await p.pass();
    assert.ok((await p.text()).includes(s.why));
  } else if (s.type === 'find') {
    assert.equal(await p.canNext(), false);
    if (!right) {
      const wrong = s.target === 'la' ? 'lv' : 'la';
      await p.part(wrong);
      assert.ok((await p.text()).includes(`That is the ${PART[wrong]}. Try again.`));
      await p.part(wrong);
      assert.ok((await p.text()).includes(s.hint), 'the second miss shows the hint');
      assert.equal(await p.canNext(), false);
    }
    await p.part(s.target);
    const text = await p.text();
    assert.ok(text.includes(`Correct: the ${PART[s.target]}.`));
    assert.ok(text.includes(s.why));
  } else if (s.type === 'site') {
    assert.equal(await p.canNext(), false);
    await p.listen();
    if (!right) {
      const wrong = SITES.find((k) => !s.target.includes(k) && k !== s.start?.site);
      await p.site(wrong);
      await p.press('This is the place');
      assert.ok((await p.text()).includes('It can be louder than that. Keep moving.'));
      await p.press('This is the place');
      assert.ok((await p.text()).includes(s.hint), 'the second miss shows the hint');
      assert.equal(await p.canNext(), false);
    }
    await p.site(s.target[0]);
    assert.equal(await p.run('__lab.S.site'), s.target[0]);
    await p.press('This is the place');
    const text = await p.text();
    assert.ok(text.includes('Correct: '));
    assert.ok(text.includes(s.why));
  } else if (s.type === 'compare') {
    assert.equal(await p.canNext(), false);
    await p.listen();
    assert.ok(!(await p.text()).includes(s.why), 'the reason comes after trying');
    for (const t of s.try) {
      if (t === 'head') await p.click((await p.run('__lab.S.head')) === 'bell' ? '#dia' : '#bell');
      else await p.site(t.slice(5));
    }
    assert.ok((await p.text()).includes(s.why));
  } else if (s.type === 'predict') {
    assert.equal(await p.canNext(), false);
    await p.press(s.options[right ? s.answer : (s.answer + 1) % s.options.length]);
    assert.ok(!(await p.text()).includes(s.why), 'no answer before the experiment');
    await p.press(s.action);
    await p.listen();
    assert.equal(await p.cue(), s.wait);
    assert.ok(!(await p.text()).includes(s.why), 'the reason comes after the wait');
    assert.equal(await p.canNext(), false);
    await p.pass();
    const text = await p.text();
    assert.ok(text.includes(s.why));
    assert.ok(text.includes(right ? 'Your prediction was right.' : `Now you have heard it. Answer: ${s.options[s.answer]}.`));
    for (const [key, value] of Object.entries(s.set ?? {})) assert.equal(await p.run(`__lab.S[${JSON.stringify(key)}]`), value);
  } else if (s.type === 'challenge') {
    assert.equal(await p.canNext(), false);
    await p.listen();
    for (let i = 0; i < s.rounds.length; i++) {
      const r = s.rounds[i];
      assert.equal(await p.run("getComputedStyle(document.getElementById('hide')).display"), 'flex', 'the pictures are hidden');
      assert.equal(await p.run("document.getElementById('tr').style.visibility"), 'hidden', 'the trace is hidden');
      assert.equal(await p.cue(), '', 'the place is not named under the pictures');
      await p.press(s.options[right ? r.answer : (r.answer + 1) % s.options.length]);
      const text = await p.text();
      assert.ok(text.includes(r.why));
      assert.ok(text.includes(right ? 'Correct.' : 'Not this one.'));
      if (i < s.rounds.length - 1) await p.press('Next sound');
    }
  } else if (s.type === 'free') {
    const labels = await p.run("[...document.querySelectorAll('#body .row button')].map(b=>b.textContent)");
    assert.ok(labels.length >= 6, 'the explore step has its controls');
    for (let i = 0; i < labels.length; i++) await p.run(`document.querySelectorAll('#body .row button')[${i}].click()`);
    assert.ok(await p.run('__lab.snd.pcm.every(Number.isFinite)'), 'every setting still gives a sound');
  }
  assert.equal(await p.canNext(), true, `${s.id}: solved, so Next is open`);
}

async function walk(p, d, right) {
  for (let i = 0; i < d.steps.length; i++) {
    assert.equal(await p.count(), `${i + 1}/${d.steps.length}`);
    await solve(p, d.steps[i], right);
    if (process.env.LAB_SHOTS) { await wait(250); await p.shot(`${d.id.split('.').pop()}-${String(i + 1).padStart(2, '0')}-${d.steps[i].id}`); }
    if (i < d.steps.length - 1) await p.next(); // الأخيرة: «إنهاء» يضغطها الاختبار نفسه
  }
}

/** لا تمرير جانبي، ولا عنصر ظاهر خارج عرض الشاشة. */
async function fits(p, what) {
  const r = await p.run(`(()=>{const w=innerWidth,out=[];for(const e of document.querySelectorAll('button,canvas,svg,input,p,h1,.card,.pane')){const b=e.getBoundingClientRect();if(!b.width||getComputedStyle(e).visibility==='hidden')continue;if(b.left<-1||b.right>w+1)out.push((e.id||e.className||e.tagName)+' '+Math.round(b.left)+'..'+Math.round(b.right))}return{over:document.documentElement.scrollWidth-w,out}})()`);
  assert.ok(r.over <= 0, `${what}: sideways scroll of ${r.over}px`);
  assert.deepEqual(r.out, [], `${what}: outside the screen`);
  // «التالي» ظاهر دائمًا في أسفل الشاشة، حتى والصفحة أطول من الشاشة (ليس في تدريب الأذن: له زرّه)
  const next = await p.run("(()=>{const e=document.getElementById('next'),b=e.getBoundingClientRect();return b.height?[b.top,b.bottom,innerHeight]:null})()");
  if (next) assert.ok(next[0] > 0 && next[1] <= next[2] + 1, `${what}: Next is not on the screen (${next.map(Math.round)})`);
}

// النماذج 3D تُرسم بالبرمجيات في headless (بطيء)، فالمهلة طويلة والاختبارات قليلة معًا.
describe('heart sounds lab page', { skip: !chrome && 'Chrome not found', concurrency: 2, timeout: 1200000 }, () => {
  test('lesson files: same step types and values the page knows; ear training covers every pair', () => {
    for (const d of Object.values(LESSONS)) {
      assert.equal(d.needs_review, true);
      assert.equal(d.engine, 'heart_sounds');
      for (const s of d.steps) assert.ok(['watch', 'find', 'site', 'compare', 'predict', 'challenge', 'free', 'summary'].includes(s.type), s.id);
    }
    assert.equal(EAR.needs_review, true);
    assert.deepEqual(EAR.sounds.map((s) => s.id), ['normal', 'as', 'mr', 'ar', 'ms']);
    assert.deepEqual(EAR.sounds.map((s) => s.name), ['Normal', 'Aortic stenosis', 'Mitral regurgitation', 'Aortic regurgitation', 'Mitral stenosis']);
    const pairs = [];
    for (const a of EAR.sounds) for (const b of EAR.sounds) if (a.id < b.id) pairs.push(`${a.id}|${b.id}`);
    assert.deepEqual(Object.keys(EAR.differences).sort(), pairs.sort(), 'one line for every pair of sounds');
    for (const line of [...Object.values(EAR.differences), ...EAR.sounds.map((s) => s.why)]) {
      assert.ok(line.length > 20 && !/\n/.test(line), 'one line');
      assert.ok(!/\d/.test(line.replace(/S[1-4]/g, '')), `no new number in: ${line}`);
    }
    // كل صوت يُسمع حيث يعلّمه الدرس (نفس المكان ورأس السمّاعة كما في تحدّي الدرس)
    const taught = [...LESSONS['broken-valve'].steps.find((s) => s.type === 'challenge').rounds.map((r) => r.set), { case: 'normal', site: 'mitral' }];
    for (const s of EAR.sounds) assert.ok(taught.some((t) => JSON.stringify(t) === JSON.stringify(s.set)), s.id);
  });

  for (const [name, d] of Object.entries(LESSONS)) {
    for (const right of [true, false]) {
      test(`${name}: start to finish with ${right ? 'right' : 'wrong'} answers`, async () => {
        const p = await open({ lesson: name });
        await p.ready();
        assert.equal(await p.run('!!__lab.ctx'), false, 'no sound before the first tap');
        await walk(p, d, right);
        assert.deepEqual((await p.out('lab.step')).map((m) => m.payload), d.steps.map((s, i) => ({ id: s.id, index: i, total: d.steps.length })));
        assert.deepEqual((await p.out('lab.ready')).map((m) => m.payload), [{ id: d.id, version: d.version }]);
        const text = await p.text();
        assert.match(text, /This is not graded\./);
        assert.match(text, /Not medically reviewed yet/);
        for (const s of d.sources) assert.ok(text.includes(s.title));
        assert.ok(await p.playing(), 'still playing on the last step');
        assert.deepEqual(await p.out('lab.completed'), [], 'Finish was not pressed yet');
        await p.next();
        const [done, ...more] = await p.out('lab.completed');
        assert.equal(more.length, 0);
        assert.equal(done.source, 'break-it-lab');
        assert.equal(done.payload.id, d.id);
        assert.deepEqual(done.payload.predictions, Object.fromEntries(d.steps.filter((s) => s.type === 'predict').map((s) => [s.id, right])));
        assert.deepEqual(done.payload.challenge, d.steps.find((s) => s.type === 'challenge').rounds.map(() => right));
        assert.equal(await p.playing(), false, 'Finish stops the sound');
        assert.deepEqual(await p.out('lab.open'), [], 'no link was followed');
        assert.deepEqual(p.errors, []);
        await p.close();
      });
    }
  }

  test('back and next: a finished step stays open; ?step resumes; step.open works', async () => {
    const p = await open({ lesson: 'heart-sounds' });
    await p.ready();
    assert.equal(await p.run("document.getElementById('back').hidden"), true);
    await solve(p, LESSONS['heart-sounds'].steps[0], true);
    await p.next();
    assert.equal(await p.count(), '2/11');
    assert.equal(await p.canNext(), false);
    assert.equal(await p.run("document.getElementById('hint').textContent"), 'Finish this step to continue.');
    await p.back();
    assert.equal(await p.count(), '1/11');
    assert.equal(await p.canNext(), true, 'no need to listen again');
    await p.next();
    assert.equal(await p.canNext(), false, 'step 2 was never solved');
    await p.run("postMessage({target:'break-it-lab',type:'step.open',payload:{index:8}},'*')");
    await p.until("document.getElementById('pn').textContent==='9/11'");
    await p.run("postMessage({target:'someone-else',type:'step.open',payload:{index:1}},'*')");
    await wait(100);
    assert.equal(await p.count(), '9/11');
    assert.deepEqual(p.errors, []);
    await p.close();
    for (const [step, shown] of [['5', '6/11'], ['99', '11/11'], ['-3', '1/11'], ['x', '1/11']]) {
      const q = await open({ lesson: 'broken-valve', step });
      await q.ready();
      assert.equal(await q.count(), shown);
      if (step === '5') { await q.back(); assert.equal(await q.canNext(), true, 'earlier steps are open'); }
      await q.close();
    }
  });

  test('sound switch: starts on Clear; Realistic shows the earphones line; volume; the note is always there', async () => {
    const p = await open({ lesson: 'broken-valve', step: '1' });
    await p.ready();
    const note = () => p.run("[document.getElementById('simNote').textContent,document.getElementById('realNote').textContent.trim(),document.getElementById('clear').getAttribute('aria-pressed'),document.getElementById('real').getAttribute('aria-pressed')]");
    assert.deepEqual(await note(), ['Simulated sound for learning', '', 'true', 'false']);
    assert.equal(await p.run('__lab.real'), false);
    assert.equal(await p.run("document.getElementById('vol').value"), '70');
    const clear = await p.run('[...__lab.snd.pcm.slice(0,40000)]');
    await p.click('#play');
    await p.until("__lab.ctx&&__lab.ctx.state==='running'", 'the sound runs after the tap');
    assert.equal(await p.playing(), true);
    await p.click('#real');
    assert.deepEqual(await note(), ['Simulated sound for learning', 'Use earphones. Real heart sounds are low and quiet.', 'false', 'true']);
    assert.equal(await p.run('__lab.real'), true);
    assert.equal(await p.playing(), true, 'switching does not stop the sound');
    const real = await p.run('[...__lab.snd.pcm.slice(0,40000)]');
    assert.ok(real.some((v, i) => Math.abs(v - clear[i]) > 1e-4), 'Realistic is a different sound');
    const rms = (a) => Math.sqrt(a.reduce((s, v) => s + v * v, 0) / a.length);
    assert.ok(rms(real) < rms(clear), 'and a quieter one');
    await p.next().catch(() => {});
    await p.run('__lab.go(3)');
    assert.equal(await p.run('__lab.real'), true, 'the choice stays from step to step');
    assert.equal(await p.run("document.getElementById('realNote').textContent.trim()"), 'Use earphones. Real heart sounds are low and quiet.');
    await p.click('#clear');
    assert.deepEqual(await note(), ['Simulated sound for learning', '', 'true', 'false']);
    // مستوى الصوت: 0 = صامت، 70 = كما هو، 100 = أعلى؛ لا يتوقف الصوت
    const gain = async (v) => { await p.run(`(()=>{const e=document.getElementById('vol');e.value=${v};e.dispatchEvent(new Event('input'))})()`); await wait(250); return p.run("(()=>{const v=+document.getElementById('vol').value/70;return v*v})()"); };
    assert.equal(await gain(0), 0);
    assert.equal(await gain(70), 1);
    assert.ok((await gain(100)) > 2 && (await gain(100)) < 2.1);
    assert.equal(await p.playing(), true);
    // رأس السمّاعة يغيّر المرشّح لا الصوت المحسوب
    await p.click('#bell');
    assert.equal(await p.run("document.getElementById('bell').getAttribute('aria-pressed')"), 'true');
    assert.deepEqual(p.errors, []);
    await p.close();
    // بالعربية: نفس السطرين بالعربية، والمحتوى إنجليزي
    const q = await open({ lesson: 'heart-sounds', lang: 'ar' });
    await q.ready();
    assert.equal(await q.run("document.getElementById('simNote').textContent"), 'صوت محاكى للتعلّم');
    await q.click('#real');
    assert.equal(await q.run("document.getElementById('realNote').textContent.trim()"), 'يُفضَّل استعمال سماعات الأذن. أصوات القلب الحقيقية منخفضة وهادئة.');
    assert.equal(await q.run("document.querySelector('#body h1').textContent"), LESSONS['heart-sounds'].steps[0].title);
    await q.close();
  });

  test('the sound stops: page hidden, frozen, left, told by the app; and never starts by itself', async () => {
    const p = await open({ lesson: 'broken-valve', step: '3' });
    await p.ready();
    const start = async () => { await p.click('#play'); await p.until('__lab.on&&!!__lab.src', 'playing'); };
    const stopped = () => p.until("!__lab.on&&!__lab.src&&document.getElementById('play').textContent==='▶ Play sound'", 'the sound stopped');
    // تبويب آخر أو قفل الشاشة: الصفحة تصير hidden
    await start();
    await p.run("Object.defineProperty(document,'hidden',{configurable:true,get:()=>true});document.dispatchEvent(new Event('visibilitychange'))");
    await stopped();
    await p.run("delete document.hidden;document.dispatchEvent(new Event('visibilitychange'))");
    await wait(200);
    assert.equal(await p.playing(), false, 'coming back does not start it again');
    // الرجوع أو إغلاق الصفحة
    await start();
    await p.run("dispatchEvent(new PageTransitionEvent('pagehide'))");
    await stopped();
    // أمر التطبيق (قفل الشاشة، مغادرة التطبيق، شاشة فوق الدرس)
    await start();
    await p.run("postMessage({target:'break-it-lab',type:'sound.stop'},location.origin)");
    await stopped();
    await start();
    await p.run("postMessage({target:'someone-else',type:'sound.stop'},location.origin)");
    await wait(150);
    assert.equal(await p.playing(), true, 'only the app can say it');
    // تدريب الأذن يتوقف بنفس الطرق
    await p.click('#earOpen');
    await p.until("__lab.E.open&&__lab.E.playing==='q'", 'the ear training plays');
    assert.equal(await p.run('__lab.on'), false, 'the lesson sound gave way');
    await p.run("postMessage({target:'break-it-lab',type:'sound.stop'},location.origin)");
    await p.until('__lab.E.playing===null&&!__lab.src', 'the ear training stopped');
    await p.press('▶ Play again', '#ear');
    await p.until("__lab.E.playing==='q'");
    await p.run("Object.defineProperty(document,'hidden',{configurable:true,get:()=>true});document.dispatchEvent(new Event('visibilitychange'))");
    await p.until('__lab.E.playing===null&&!__lab.src', 'hidden stops the ear training');
    await p.run('delete document.hidden');
    // الصفحة المجمّدة فعلًا (المتصفح يجمّد التبويب في الخلفية): حدث freeze الحقيقي
    await p.press('▶ Play again', '#ear');
    await p.until("__lab.E.playing==='q'");
    await p.call('Page.setWebLifecycleState', { state: 'frozen' });
    await p.call('Page.setWebLifecycleState', { state: 'active' });
    await p.until('__lab.E.playing===null&&!__lab.src', 'freeze stops the sound');
    assert.deepEqual(p.errors, []);
    await p.close();
  });

  test('inside the web app: messages reach the parent, sound.stop comes from it, about:blank ends everything', async () => {
    const p = await open({}, { page: 'parent.html', frame: true });
    await p.until("typeof __lab==='object'&&!!__lab.snd", 'the page inside the frame');
    const got = () => p.call('Runtime.evaluate', { expression: 'got', returnByValue: true }).then((r) => r.result.value);
    assert.deepEqual((await got()).filter((m) => m.type === 'lab.ready').map((m) => [m.source, m.payload.id]), [['break-it-lab', 'bs.cvs.heart-sounds-lab']]);
    await p.click('#play');
    await p.until('__lab.on&&!!__lab.src', 'playing inside the frame');
    await p.call('Runtime.evaluate', { expression: "document.getElementById('f').contentWindow.postMessage({target:'break-it-lab',type:'sound.stop'},location.origin)" });
    await p.until('!__lab.on&&!__lab.src', 'the app stopped the sound');
    await p.click('#play');
    await p.until('__lab.on&&!!__lab.src');
    // الرجوع في التطبيق: lab_surface_web.dart يضع about:blank في الـiframe
    await p.call('Runtime.evaluate', { expression: "window.old=document.getElementById('f').contentWindow.__lab.ctx;document.getElementById('f').src='about:blank'" });
    for (let i = 0; i < 100; i++) {
      const { result } = await p.call('Runtime.evaluate', { expression: "document.getElementById('f').contentWindow.location.href==='about:blank'&&typeof document.getElementById('f').contentWindow.__lab==='undefined'", returnByValue: true });
      if (result.value) break;
      await wait(40);
    }
    const state = await p.call('Runtime.evaluate', { expression: 'old.state', returnByValue: true });
    assert.notEqual(state.result.value, 'running', 'the audio of the page that was left is not running');
    await p.close();
  });

  test('Train your ear: no picture, no name, feedback at once, both sounds after a miss, score for the round only', async () => {
    const p = await open({ lesson: 'heart-sounds' });
    await p.ready();
    const before = (await p.out()).length;
    assert.equal(await p.run("document.getElementById('earOpen').textContent"), 'Train your ear');
    await p.click('#earOpen'); // من صفحة المختبر، في أي خطوة
    await p.until("__lab.E.open&&__lab.E.playing==='q'", 'the first sound plays');
    const seen = (id) => p.run(`(()=>{const e=document.getElementById(${JSON.stringify(id)}),b=e.getBoundingClientRect();return b.width>0&&b.height>0&&getComputedStyle(e).visibility!=='hidden'})()`);
    for (const id of ['hw', 'h3d', 'c2d', 'tr', 'top', 'nav', 'body']) assert.equal(await seen(id), false, `${id} is not shown`);
    for (const id of ['clear', 'real', 'vol', 'simNote', 'earPlay', 'earClose']) assert.equal(await seen(id), true, `${id} is shown`);
    assert.equal(await p.run("document.getElementById('simNote').textContent"), 'Simulated sound for learning');
    assert.equal(await p.run("document.getElementById('earCount').textContent"), 'Sound 1');
    assert.equal(await p.run("document.getElementById('earScore').textContent"), '');
    assert.deepEqual(await p.run("[...document.querySelectorAll('#earBody .opts button')].map(b=>b.textContent)"), EAR.sounds.map((s) => s.name));
    const cur = () => p.run('({id:__lab.E.cur.def.id,hr:__lab.E.cur.hr})');
    const first = await cur();
    const def = (id) => EAR.sounds.find((s) => s.id === id);
    const card = () => p.run("document.querySelector('#ear .card').innerText");
    assert.ok(!(await card()).includes(def(first.id).why), 'nothing gives the answer away');

    // إجابة صحيحة: الرد فورًا، والنتيجة 1 من 1
    await p.press(def(first.id).name, '#earBody');
    let text = await card();
    assert.ok(text.includes(`Correct: ${def(first.id).name.toLowerCase()}.`));
    assert.ok(text.includes(def(first.id).why));
    assert.ok(text.includes('Right answers: 1 of 1. This round only. It does not count towards any score.'));
    assert.equal(await p.run("document.querySelectorAll('#earBody [data-play]').length"), 0, 'no comparison after a right answer');
    assert.equal(await p.run('__lab.E.playing'), 'q', 'the sound goes on while the student reads');

    // إجابة خاطئة: الصوت الصحيح ثم المختار، وسطر الفرق من الملف
    await p.press('Next sound', '#earBody');
    await p.until("__lab.E.n===2&&__lab.E.playing==='q'");
    const second = await cur();
    assert.notEqual(second.id, first.id, 'never the same sound twice in a row');
    const wrong = EAR.sounds.find((s) => s.id !== second.id);
    await p.press(wrong.name, '#earBody');
    text = await card();
    assert.ok(text.includes(`Not this one. It was ${def(second.id).name.toLowerCase()}.`));
    assert.ok(text.includes(EAR.differences[[second.id, wrong.id].sort().join('|')]), 'one line on how they differ');
    assert.ok(text.includes('Right answers: 1 of 2.'));
    assert.deepEqual(await p.run("[...document.querySelectorAll('#earBody [data-play]')].map(b=>b.textContent)"), [`▶ ${def(second.id).name}`, `▶ ${wrong.name}`]);
    assert.equal(await p.run('__lab.E.playing'), 'right', 'first the right sound');
    await p.until("__lab.E.playing==='chosen'", 'then the chosen one', 400);
    await p.until('__lab.E.playing===null', 'then silence', 400);
    await p.click('#earBody [data-play=chosen]'); // كل واحد منهما يُعاد بزرّه
    await p.until("__lab.E.playing==='chosen'");
    await p.click('#earPlay');
    await p.until("__lab.E.playing==='q'", 'the mystery sound again');
    await p.click('#earPlay');
    await p.until('__lab.E.playing===null&&!__lab.src', 'and it can be stopped');
    await p.shot('ear-training-wrong-answer');

    // Realistic ومستوى الصوت يعملان هنا أيضًا
    await p.click('#real');
    assert.equal(await p.run('__lab.real'), true);
    assert.equal(await p.run("document.getElementById('realNote').textContent.trim()"), 'Use earphones. Real heart sounds are low and quiet.');
    await p.click('#clear');

    // جولات كثيرة: لا تكرار متتاليًا، كل الأصوات تظهر، والنبض يتغيّر قليلًا
    const ids = [second.id], rates = new Set([first.hr, second.hr]);
    for (let i = 0; i < 45; i++) {
      await p.press('Next sound', '#earBody');
      const c = await cur();
      assert.notEqual(c.id, ids.at(-1), 'never the same sound twice in a row');
      assert.ok(c.hr >= 62 && c.hr <= 80 && Number.isInteger(c.hr), `heart rate ${c.hr}`);
      ids.push(c.id);
      rates.add(c.hr);
      await p.press(def(c.id).name, '#earBody');
    }
    assert.deepEqual([...new Set(ids)].sort(), EAR.sounds.map((s) => s.id).sort(), 'every sound comes up');
    assert.ok(rates.size >= 6, 'the heart rate varies');
    assert.ok((await card()).includes('Right answers: 46 of 47.'));

    // لا وقت محدّد، والطالب ينهي متى أراد؛ لا شيء يُرسل للتطبيق ولا يُحفظ
    await p.click('#earClose');
    await p.until('!__lab.E.open&&!__lab.src', 'closed and silent');
    for (const id of ['hw', 'tr', 'top', 'nav', 'body', 'clear', 'vol', 'simNote']) assert.equal(await seen(id), true, `${id} is back`);
    assert.equal((await p.out()).length, before, 'nothing was sent to the app');
    assert.equal(await p.run('localStorage.length+sessionStorage.length+document.cookie.length'), 0, 'nothing was stored');
    assert.equal(await p.count(), '1/11', 'the lesson is where it was');
    await p.click('#earOpen');
    await p.until("__lab.E.open&&__lab.E.n===1");
    assert.equal(await p.run("document.getElementById('earScore').textContent"), '', 'a new round starts from zero');
    await p.click('#earClose');
    assert.deepEqual(p.errors, []);
    await p.close();
  });

  test('Train your ear opens from the end of both lessons; the station link only where the app can open it', async () => {
    for (const [name, d] of Object.entries(LESSONS)) {
      for (const station of [false, true]) {
        const p = await open({ lesson: name, step: String(d.steps.length - 1), ...(station ? { station: '1' } : {}) });
        await p.ready();
        const chips = await p.run("[...document.querySelectorAll('#body .chip')].map(b=>b.textContent)");
        const link = station && name === 'broken-valve';
        assert.deepEqual(chips, link ? ['Train your ear', 'Practise listening in the station'] : ['Train your ear'], `${name} station=${station}`);
        if (link) {
          await p.click('#play');
          await p.until('__lab.on&&!!__lab.src');
          await p.press('Practise listening in the station');
          assert.deepEqual((await p.out('lab.open')).map((m) => m.payload), [{ target: 'station' }], 'no disease and no case is named');
          assert.equal(await p.playing(), false, 'the sound stops before the app opens the station');
          assert.deepEqual(await p.out('lab.completed'), []);
        }
        await p.press('Train your ear');
        await p.until("__lab.E.open&&__lab.E.playing==='q'", `${name}: ear training from the summary`);
        await p.click('#earClose');
        await p.until('!__lab.E.open');
        assert.equal(await p.count(), `${d.steps.length}/${d.steps.length}`);
        await p.next();
        assert.equal((await p.out('lab.completed')).length, 1, 'Finish still works after the practice');
        assert.deepEqual(p.errors, []);
        await p.close();
      }
    }
  });

  test('3D heart and chest: the models load, the valves move with the beat, the five places sit on the chest', async (t) => {
    const p = await open({ lesson: 'heart-sounds', step: '1' }); // «find» بالحركة البطيئة
    await p.ready();
    if (!(await p.models())) { t.skip('this browser has no WebGL: the fallback is covered by the next test'); await p.close(); return; }
    assert.equal(await p.run("document.getElementById('loadHeart').hidden&&document.getElementById('loadChest').hidden"), true);
    // الصمّامات تتحرك مع النبضة: فتحة الصمّام في الإطار تتغيّر بين الانقباض والانبساط
    const opening = [];
    await p.run("window.fr=[];(()=>{const s=__lab.stage,f=s.frame;s.frame=a=>{fr.push([a.mitral,a.aortic]);return f.call(s,a)}})()");
    const range = (i) => (opening.length ? Math.max(...opening.map((o) => o[i])) - Math.min(...opening.map((o) => o[i])) : 0);
    for (let i = 0; i < 300 && !(range(0) > .6 && range(1) > .6); i++) { await wait(100); opening.push(...await p.run('fr.splice(0)')); }
    assert.ok(opening.length > 3, `the 3D heart is being drawn (${opening.length} frames)`);
    assert.ok(range(0) > .6 && range(1) > .6, `both valves open and close (${range(0).toFixed(2)}, ${range(1).toFixed(2)})`);
    // ضغطة على الصمّام في القلب 3D تجيب خطوة «حدّد»
    const at = await p.run("(()=>{const a=__lab.stage.anchor('mitral'),r=document.getElementById('h3d').getBoundingClientRect();return a&&{x:r.left+a.x,y:r.top+a.y}})()");
    assert.ok(at, 'the mitral valve has a place in the 3D picture');
    await p.run(`document.getElementById('h3d').dispatchEvent(new MouseEvent('click',{bubbles:true,clientX:${at.x},clientY:${at.y}}))`);
    assert.ok((await p.text()).includes('Correct: the mitral valve.'));
    // أماكن الاستماع على الصدر: A يمين المريض (يسار الصورة)، M الأدنى وإلى يسار المريض، والترتيب من الأعلى للأسفل
    const s = await p.run(`Object.fromEntries(${JSON.stringify(SITES)}.map(k=>[k,__lab.stage.site(k)]))`);
    for (const k of SITES) assert.ok(s[k] && Number.isFinite(s[k].x), `${k} is on the chest`);
    assert.ok(s.aortic.x < s.pulmonary.x, 'aortic on the patient\'s right, pulmonary on the left');
    assert.ok(Math.abs(s.aortic.y - s.pulmonary.y) < 12, 'both in the second space');
    assert.ok(s.pulmonary.y < s.erb.y && s.erb.y < s.tricuspid.y && s.tricuspid.y < s.mitral.y, 'second, third, fourth, fifth space');
    assert.ok(s.mitral.x > s.tricuspid.x + 20, 'the apex is further to the patient\'s left');
    assert.deepEqual(p.errors, []);
    await p.shot('3d-find-desktop');
    await p.close();
  });

  test('a server without the 3D models: the lesson still works with the cut-away and the chest places', async () => {
    const p = await open({ lesson: 'broken-valve' }, { page: 'bare/lab-sounds/index.html' });
    await p.ready();
    assert.equal(await p.models(), false);
    assert.equal(await p.run("getComputedStyle(document.getElementById('heartPane')).display"), 'none');
    assert.equal(await p.run("document.getElementById('cutPane').getBoundingClientRect().width>100"), true);
    await solve(p, LESSONS['broken-valve'].steps[0], true);
    await p.next();
    await solve(p, LESSONS['broken-valve'].steps[1], true);
    await p.next();
    await solve(p, LESSONS['broken-valve'].steps[2], false); // أماكن الاستماع بلا نموذج
    await p.run('__lab.go(7)');
    await solve(p, LESSONS['broken-valve'].steps[7], true); // «حدّد» على المقطع
    assert.deepEqual(p.errors.filter((e) => !/404|Failed to load/.test(e)), []);
    await p.close();
  });

  test('phone, tablets upright and on their side, desktop; both languages: nothing sideways, places easy to tap', async () => {
    // 1133x644: آيباد على جنبه داخل التطبيق (شريط العنوان يأخذ من الارتفاع). 1280x700: نافذة حاسوب قصيرة.
    for (const [width, height] of [[360, 640], [700, 900], [768, 1024], [1024, 768], [1133, 644], [1280, 700], [1366, 1024]]) {
      for (const lang of ['en', 'ar']) {
        const what = `${width}x${height} ${lang}`;
        const p = await open({ lesson: 'heart-sounds', lang, step: '4' }, { width, height }); // خطوة السمّاعة
        await p.ready();
        await p.models();
        await wait(300);
        await fits(p, `${what} stethoscope step`);
        // الأماكن الخمسة ظاهرة داخل الصدر، كل زر 44 على الأقل، والمراكز متباعدة
        const sites = await p.run("(()=>{const c=document.getElementById('chestPane').getBoundingClientRect();return{c:[c.left,c.top,c.right,c.bottom],v:getComputedStyle(document.getElementById('chestPane')).visibility,s:[...document.querySelectorAll('#sites .site')].map(b=>{const r=b.getBoundingClientRect();return[r.left+r.width/2,r.top+r.height/2,r.width,r.height]})}})()");
        assert.equal(sites.v, 'visible', `${what}: the chest is shown on the stethoscope step`);
        assert.equal(sites.s.length, 5);
        for (const [x, y, w, h] of sites.s) {
          assert.ok(w >= 44 && h >= 44, `${what}: a place is ${w}x${h}`);
          assert.ok(x - 15 >= sites.c[0] && x + 15 <= sites.c[2] && y - 15 >= sites.c[1] && y + 15 <= sites.c[3], `${what}: a place is outside the chest picture`);
        }
        let near = 1e9;
        for (let i = 0; i < 5; i++) for (let j = i + 1; j < 5; j++) near = Math.min(near, Math.hypot(sites.s[i][0] - sites.s[j][0], sites.s[i][1] - sites.s[j][1]));
        assert.ok(near >= 40, `${what}: two places are only ${near.toFixed(0)}px apart`);
        // الضغط على مركز كل مكان يختاره هو لا جاره
        for (let i = 0; i < 5; i++) {
          const hit = await p.run(`(()=>{const e=document.elementFromPoint(${sites.s[i][0]},${sites.s[i][1]});return[...document.querySelectorAll('#sites .site')].indexOf(e&&e.closest('.site'))})()`);
          assert.equal(hit, i, `${what}: tapping ${SITES[i]} hits ${SITES[hit]}`);
        }
        await p.shot(`size-${width}x${height}-${lang}-stethoscope`);
        // خطوة توقّع بنص طويل وأزرار، ثم تدريب الأذن بعد إجابة خاطئة (أطول محتوى)
        await p.run('__lab.go(5)');
        await wait(200);
        await fits(p, `${what} predict step`);
        if (width < 720) { // على الهاتف: صورة واحدة في المرة، والتبديل بزرّين
          assert.equal(await p.run("getComputedStyle(document.getElementById('chestPane')).visibility"), 'hidden');
          await p.click('#tabChest');
          assert.equal(await p.run("getComputedStyle(document.getElementById('chestPane')).visibility"), 'visible');
          assert.equal(await p.run("getComputedStyle(document.getElementById('cutPane')).visibility"), 'hidden');
          await p.click('#tabHeart');
        } else {
          for (const id of ['cutPane', 'chestPane']) assert.equal(await p.run(`getComputedStyle(document.getElementById('${id}')).visibility`), 'visible');
        }
        await p.shot(`size-${width}x${height}-${lang}-predict`);
        await p.click('#earOpen');
        await p.until('__lab.E.open&&!!__lab.E.cur');
        const cur = await p.run('__lab.E.cur.def.id');
        await p.press(EAR.sounds.find((s) => s.id !== cur).name, '#earBody');
        await wait(150);
        await fits(p, `${what} ear training`);
        await p.shot(`size-${width}x${height}-${lang}-ear`);
        assert.deepEqual(p.errors, [], what);
        await p.close();
      }
    }
  });
});
