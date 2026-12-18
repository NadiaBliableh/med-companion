// Run with MED_CHROME_DEBUG and MED_WEB_ORIGIN pointing at a Chrome debugger
// and the local Flutter Web server. This exercises the shipped GLB in WebGL.
const assert = require('node:assert/strict');
const test = require('node:test');
const { setTimeout: wait } = require('node:timers/promises');

const debug = process.env.MED_CHROME_DEBUG;
const origin = process.env.MED_WEB_ORIGIN;

test('all valve leaflets deform and restore their original geometry in Chrome', {
  skip: !debug || !origin,
  timeout: 60000,
}, async () => {
  const pageUrl = new URL('/heart_explorer/chamber-cutaway.html', origin);
  const tab = await (await fetch(`${debug}/json/new?${encodeURIComponent(pageUrl)}`, {
    method: 'PUT',
  })).json();
  const socket = new WebSocket(tab.webSocketDebuggerUrl);
  let sequence = 0;
  try {
    await new Promise((resolve, reject) => {
      socket.onopen = resolve;
      socket.onerror = reject;
    });
    async function evaluate(expression) {
      const response = await new Promise((resolve, reject) => {
        const id = ++sequence;
        function receive(event) {
          const message = JSON.parse(event.data);
          if (message.id !== id) return;
          socket.removeEventListener('message', receive);
          if (message.error) reject(message.error);
          else resolve(message.result);
        }
        socket.addEventListener('message', receive);
        socket.send(JSON.stringify({ id, method: 'Runtime.evaluate', params: {
          expression, returnByValue: true,
        } }));
      });
      if (response.exceptionDetails) throw Error(response.exceptionDetails.exception.description);
      return response.result.value;
    }

    // A new DevTools tab can still have a body belonging to about:blank.
    const ready = `location.href === ${JSON.stringify(pageUrl.href)} && document.readyState === 'complete'`;
    for (let i = 0; i < 40 && !(await evaluate(ready)); i++) await wait(200);
    assert.equal(await evaluate(ready), true, 'Heart Explorer page did not finish loading');
    await evaluate(`(() => {
      window.motionFrame = document.createElement('iframe');
      motionFrame.style.cssText = 'width:100%;height:100%;border:0';
      document.body.replaceChildren(motionFrame);
      motionFrame.src = 'heart-natural-separated.html?embed=1&valveLab=1&attempt=motion-test';
    })()`);
    const component = "motionFrame.contentDocument?.querySelector('#heart')?.components?.['heart-explorer']";
    for (let i = 0; i < 50 && !(await evaluate(`!!(${component})?.root`)); i++) await wait(200);
    assert.equal(await evaluate(`!!(${component})?.root`), true);

    async function update(payload) {
      const command = JSON.stringify({channel: 'med-companion-heart', version: 1,
        attempt: 'motion-test', type: 'simulation.update', payload: {lessonId: 2, ...payload}});
      await evaluate(`motionFrame.contentWindow.postMessage(${JSON.stringify(command)}, location.origin)`);
    }

    await update({structureId: null, focus: false, cameraRevision: 1});
    await wait(600);
    assert.equal(await evaluate(`(() => {
      const c = ${component}, T = motionFrame.contentWindow.AFRAME.THREE;
      const box = new T.Box3().setFromObject(c.root);
      for (const x of [box.min.x, box.max.x]) {
        for (const y of [box.min.y, box.max.y]) {
          for (const z of [box.min.z, box.max.z]) {
            const point = new T.Vector3(x,y,z).project(c._cam3);
            if (Math.abs(point.x) >= 1 || Math.abs(point.y) >= 1) return false;
          }
        }
      }
      return true;
    })()`), true, 'complete-heart reset contains all projected bounding-box corners');

    const routes = [
      ['right_atrium', 'tricuspid', 'right_ventricle', 2],
      ['right_ventricle', 'pulmonary_valve', 'pulmonary_arteries', 3],
      ['left_atrium', 'mitral', 'left_ventricle', 1],
      ['left_ventricle', 'aortic_valve', 'aorta', 3],
    ];
    for (const [inlet, structureId, outlet, count] of routes) {
      const axis = [inlet, structureId, outlet];
      const common = {pressureLab: true, structureId, forwardAxis: axis, cameraRevision: 0};
      await update({...common, opening: .70, path: axis});
      const moved = `(() => { const c = ${component};
        return c._leafletMotion?.parts.filter(part => part.positions.array.some((value, index) =>
          Math.abs(value - part.original.attributes.position.array[index]) > .00001)).length;
      })()`;
      for (let i = 0; i < 25 && (await evaluate(moved)) !== count; i++) await wait(100);
      assert.equal(await evaluate(moved), count, structureId);
      await update({...common, opening: 0});
      const closed = `(() => { const c = ${component};
        return !c._flow && c._leafletMotion?.parts.every(part => part.positions.array.every((value, index) =>
          value === part.original.attributes.position.array[index]));
      })()`;
      for (let i = 0; i < 35 && !(await evaluate(closed)); i++) await wait(100);
      assert.equal(await evaluate(closed), true, structureId);
      await evaluate(`window.originals = (${component})._leafletMotion.parts.map(part => [part.mesh, part.original]); true`);
      await update({structureId: null});
      await wait(200);
      assert.equal(await evaluate('originals.every(([mesh, geometry]) => mesh.geometry === geometry)'), true);
    }
  } finally {
    socket.close();
    await fetch(`${debug}/json/close/${tab.id}`);
  }
});
