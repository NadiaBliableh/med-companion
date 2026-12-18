// Set MED_CHROME_DEBUG and MED_WEB_ORIGIN to test in a local Chrome instance.
const assert = require('node:assert/strict');
const test = require('node:test');
const { setTimeout: wait } = require('node:timers/promises');

const debug = process.env.MED_CHROME_DEBUG;
const origin = process.env.MED_WEB_ORIGIN;

test('circulation bridge moves the tracer and restores leaflet geometry', {
  skip: !debug || !origin, timeout: 45000,
}, async () => {
  const url = new URL('/heart_explorer/chamber-cutaway.html', origin);
  const tab = await (await fetch(`${debug}/json/new?${encodeURIComponent(url)}`, {method:'PUT'})).json();
  const socket = new WebSocket(tab.webSocketDebuggerUrl);
  let sequence = 0;
  try {
    await new Promise((resolve, reject) => { socket.onopen = resolve; socket.onerror = reject; });
    async function evaluate(expression) {
      const response = await new Promise((resolve, reject) => {
        const id = ++sequence;
        function reply(event) {
          const message = JSON.parse(event.data);
          if (message.id !== id) return;
          socket.removeEventListener('message', reply);
          if (message.error) reject(message.error);
          else resolve(message.result);
        }
        socket.addEventListener('message', reply);
        socket.send(JSON.stringify({id, method:'Runtime.evaluate', params:{expression,returnByValue:true}}));
      });
      if (response.exceptionDetails) throw Error(response.exceptionDetails.exception.description);
      return response.result.value;
    }
    // A new DevTools tab can still have a body belonging to about:blank.
    const ready = `location.href === ${JSON.stringify(url.href)} && document.readyState === 'complete'`;
    for (let i = 0; i < 40 && !(await evaluate(ready)); i++) await wait(200);
    assert.equal(await evaluate(ready), true, 'Heart Explorer page did not finish loading');
    await evaluate(`window.frame = document.createElement('iframe'); document.body.replaceChildren(frame);
      frame.src='heart-natural-separated.html?embed=1&circulationLab=1&attempt=flow-test'`);
    const viewer = "frame.contentDocument?.querySelector('#heart')?.components?.['heart-explorer']";
    for (let i=0; i<50 && !(await evaluate(`!!(${viewer})?.root`)); i++) await wait(200);
    assert.equal(await evaluate(`!!(${viewer})?.root`), true);

    async function send(payload) {
      const message = JSON.stringify({channel:'med-companion-heart',version:1,attempt:'flow-test',type:'simulation.update',
        payload:{lessonId:3,journey:true,cameraRevision:0,...payload}});
      await evaluate(`frame.contentWindow.postMessage(${JSON.stringify(message)},location.origin)`);
      await wait(200);
    }
    await send({structureId:null,reducedMotion:true});
    assert.equal(await evaluate(`(() => {
      const c = ${viewer}, T = frame.contentWindow.AFRAME.THREE;
      const bounds = new T.Box3().setFromObject(c.root);
      for(const x of [bounds.min.x,bounds.max.x]) {
        for(const y of [bounds.min.y,bounds.max.y]) {
          for(const z of [bounds.min.z,bounds.max.z]) {
            const corner = new T.Vector3(x,y,z).project(c._cam3);
            if (Math.abs(corner.x) >= 1 || Math.abs(corner.y) >= 1) return false;
          }
        }
      }
      return true;
    })()`),true);
    const right = {structureId:'tricuspid',path:['tricuspid','right_ventricle'],oxygenation:'oxygenPoor',
      valveAxis:['right_atrium','tricuspid','right_ventricle']};
    await send({...right,flowProgress:0,trail:true});
    await evaluate(`window.originals = (${viewer})._leafletMotion.parts.map(p=>[p.mesh,p.original]); true`);
    assert.equal(await evaluate(`(${viewer})._flow.particle.material.color.getHexString()`),'57aaff');
    const start = await evaluate(`(${viewer})._flow.particle.position.toArray()`);
    assert.equal(await evaluate(`(${viewer})._flow.trail.every(({dot})=>!dot.visible)`),true);
    await send({...right,flowProgress:1,trail:true});
    assert.notDeepEqual(await evaluate(`(${viewer})._flow.particle.position.toArray()`),start);
    assert.equal(await evaluate(`(${viewer})._flow.trail.every(({dot})=>dot.visible)`),true);
    await send({...right,flowProgress:1,trail:false});
    assert.equal(await evaluate(`(${viewer})._flow.trail.every(({dot})=>!dot.visible)`),true);
    await send({structureId:'lungs',flowProgress:.5});
    assert.equal(await evaluate(`(${viewer})._flow===null && originals.every(([mesh,geometry])=>mesh.geometry===geometry)`),true);
    await send({structureId:'pulmonary_veins', path:['pulmonary_veins','left_atrium'],oxygenation:'oxygenRich',flowProgress:.5});
    assert.equal(await evaluate(`(${viewer})._flow.particle.material.color.getHexString()`),'ff5b71');
  } finally {
    socket.close();
    await fetch(`${debug}/json/close/${tab.id}`);
  }
});
