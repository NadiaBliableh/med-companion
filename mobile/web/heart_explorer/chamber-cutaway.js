'use strict';

const channel = 'med-companion-chamber-cutaway';
const rendererFrame = document.getElementById('model');
const chambers = new Map([
  ['right atrium', 'right_atrium'],
  ['right ventricle', 'right_ventricle'],
  ['left atrium', 'left_atrium'],
  ['left ventricle', 'left_ventricle'],
]);
const colors = new Map([
  ['explore', '#37dada'], ['correct', '#34d399'], ['incorrect', '#f87171'],
]);
// App WebView (Android/iOS): this page is the top window, so messages go through
// the injected MedCompanionHeart channel instead of window.parent.
const appChannel = () => {
  const ch = window.parent === window ? window.MedCompanionHeart : null;
  return ch && typeof ch.postMessage === 'function' ? ch : null;
};
const send = (type, fields = {}) => {
  const data = JSON.stringify({channel, type, ...fields});
  const app = appChannel();
  if (app) app.postMessage(data);
  else window.parent.postMessage(data, location.origin);
};

function init() {
  const rendererWindow = rendererFrame.contentWindow;
  const sceneDocument = rendererFrame.contentDocument;
  const heart = sceneDocument.getElementById('heart').components['heart-explorer'];
  const three = rendererWindow.AFRAME.THREE;
  const scene = heart.el.sceneEl;
  const canvas = scene.canvas;
  const meshes = heart.all.filter(mesh => chambers.has(heart._name(mesh).toLowerCase()));
  const chamberId = mesh => chambers.get(heart._name(mesh).toLowerCase());
  if (new Set(meshes.map(chamberId)).size !== chambers.size) {
    throw new Error('The model must contain all four anatomical chamber meshes.');
  }

  const style = sceneDocument.createElement('style');
  style.textContent = '#info, #scenarios, #references, #hint, #fsBtn, #viewbar, .a-enter-vr {display:none!important}';
  sceneDocument.head.append(style);
  const sections = meshes.map(mesh => new three.Box3().setFromObject(mesh));
  // Section the anterior surface of each chamber without modifying the GLB.
  // Per-chamber depth preserves the posterior atria in this teaching view.
  const planes = new Map(meshes.map((mesh, index) => {
    const {min, max} = sections[index];
    return [mesh, new three.Plane(new three.Vector3(0, 0, -1), min.z + (max.z - min.z) * .62)];
  }));
  scene.renderer.localClippingEnabled = true;
  for (const mesh of heart.all) {
    mesh.visible = planes.has(mesh);
    if (!mesh.visible) continue;
    mesh.material.clippingPlanes = [planes.get(mesh)];
    mesh.material.needsUpdate = true;
    mesh.userData.cutawayColor = mesh.material.color.clone();
  }

  // Frame this smaller set of meshes in the Visual Lab's own viewer instance.
  const framing = new three.Box3();
  sections.forEach(box => framing.union(box));
  const center = framing.getCenter(new three.Vector3());
  const size = framing.getSize(new three.Vector3());
  const camera = scene.camera;
  const halfFov = three.MathUtils.degToRad(camera.fov / 2);
  const aspect = canvas.clientWidth / canvas.clientHeight;
  const distance = Math.max(size.y, size.x / aspect) / (2 * Math.tan(halfFov));
  const orbit = heart._controls();
  if (orbit && Number.isFinite(distance)) {
    orbit.target.copy(center);
    camera.position.copy(center).add(new three.Vector3(0, 0, distance * 1.3 + size.z / 2));
    orbit.update();
  }

  function highlight(id, tone) {
    heart.clearSelection();
    for (const mesh of meshes) {
      mesh.material.color.copy(mesh.userData.cutawayColor);
      if (chamberId(mesh) === id && colors.has(tone)) mesh.material.color.set(colors.get(tone));
    }
  }

  const ray = new three.Raycaster();
  const pointer = new three.Vector2();
  let press;
  canvas.addEventListener('pointerdown', event => {
    press = event.isPrimary && event.button === 0 ? [event.clientX, event.clientY] : null;
  });
  canvas.addEventListener('pointermove', event => {
    if (press && Math.hypot(event.clientX - press[0], event.clientY - press[1]) > 5) press = null;
  });
  canvas.addEventListener('pointercancel', () => { press = null; });
  canvas.addEventListener('pointerup', event => {
    // Clear the embedded explorer's own selection. Only visible, sectioned
    // surfaces can answer an identification question in the Visual Lab.
    heart.clearSelection();
    const start = press;
    press = null;
    if (!start || Math.hypot(event.clientX - start[0], event.clientY - start[1]) > 5) return;
    const bounds = canvas.getBoundingClientRect();
    pointer.set(2 * (event.clientX - bounds.left) / bounds.width - 1,
      1 - 2 * (event.clientY - bounds.top) / bounds.height);
    ray.setFromCamera(pointer, scene.camera);
    const hit = ray.intersectObjects(meshes).find(entry =>
      planes.get(entry.object).distanceToPoint(entry.point) >= 0);
    send('select', {chamber: hit ? chamberId(hit.object) : null});
  });

  const receive = data => {
    if (typeof data !== 'string' || data.length > 1024) return;
    let message;
    try { message = JSON.parse(data); } catch { return; }
    if (message?.channel === channel && message.type === 'highlight') {
      highlight(message.chamber, message.tone);
    }
  };
  window.addEventListener('message', event => {
    if (event.source !== window.parent || event.origin !== location.origin) return;
    receive(event.data);
  });
  // App WebView commands arrive via runJavaScript, same validation as above.
  if (window.parent === window) window.mcCutawayFromApp = receive;
  send('ready');
}

function initializeOnReady(event) {
  if (event.source !== rendererFrame.contentWindow || event.origin !== location.origin ||
    typeof event.data !== 'string') return;
  let message;
  try { message = JSON.parse(event.data); } catch { return; }
  if (message?.channel !== 'med-companion-heart' || message.attempt !== 'cutaway') return;
  if (message.type !== 'viewer.ready' && message.type !== 'viewer.error') return;
  window.removeEventListener('message', initializeOnReady);
  try {
    if (message.type === 'viewer.error') throw new Error('Heart model failed to load.');
    init();
  } catch (error) {
    console.error(error);
    send('error');
  }
}

window.addEventListener('message', initializeOnReady);
rendererFrame.src = 'heart-natural-separated.html?embed=1&attempt=cutaway';
