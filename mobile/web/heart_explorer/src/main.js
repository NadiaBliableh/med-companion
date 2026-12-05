import * as THREE from "three";
import { OrbitControls } from "three/addons/controls/OrbitControls.js";
import { GLTFLoader } from "three/addons/loaders/GLTFLoader.js";

import { chambers, modelCredits } from "./chambers.js";

const MODEL_URL = "./public/models/heart-natural.glb";

// ---- DOM ----
const holder = document.getElementById("canvas-holder");
const loadingEl = document.getElementById("loading");
const errorEl = document.getElementById("error");
const errorMsg = document.getElementById("error-msg");
const retryBtn = document.getElementById("retry-btn");
const toastEl = document.getElementById("toast");
const chamberListEl = document.getElementById("chamber-list");
const infoCardEl = document.getElementById("info-card");
const focusBtn = document.getElementById("focus-btn");
const hideBtn = document.getElementById("hide-btn");
const showAllBtn = document.getElementById("showall-btn");
const resetBtn = document.getElementById("reset-btn");
const hiddenWrap = document.getElementById("hidden-wrap");
const hiddenListEl = document.getElementById("hidden-list");
const sourcesBtn = document.getElementById("sources-btn");
const sourcesModal = document.getElementById("sources-modal");
const sourcesClose = document.getElementById("sources-close");
const sourcesBody = document.getElementById("sources-body");

// ---- three.js core ----
const scene = new THREE.Scene();
scene.background = new THREE.Color(0x050608);

const camera = new THREE.PerspectiveCamera(45, 1, 0.01, 1000);

const renderer = new THREE.WebGLRenderer({ antialias: true });
renderer.setPixelRatio(Math.min(window.devicePixelRatio, 2));
renderer.outputColorSpace = THREE.SRGBColorSpace;
holder.appendChild(renderer.domElement);

scene.add(new THREE.HemisphereLight(0xffffff, 0x334155, 1.1));
const dir = new THREE.DirectionalLight(0xffffff, 1.4);
dir.position.set(2, 3, 4);
scene.add(dir);
const dir2 = new THREE.DirectionalLight(0xffffff, 0.6);
dir2.position.set(-3, -1, -2);
scene.add(dir2);

const controls = new OrbitControls(camera, renderer.domElement);
controls.enableDamping = true;
controls.dampingFactor = 0.08;

// One shared highlight material (reused — no per-selection allocation).
// Solid colour + emissive so the chamber stands out clearly. NO wireframe.
const highlightMat = new THREE.MeshStandardMaterial({
  color: 0x4fd1c5,
  emissive: 0x1f6b64,
  emissiveIntensity: 0.55,
  roughness: 0.5,
  metalness: 0.0,
});

let root = null; // loaded model root
const meshToChamber = new Map(); // Mesh -> chamber key
const chamberMeshes = new Map(); // chamber key -> [Mesh]
const highlighted = new Set(); // currently highlighted meshes
const hiddenChambers = new Map(); // chamber key -> [Mesh] (hidden)
let currentKey = null;
const initialCam = { pos: new THREE.Vector3(), target: new THREE.Vector3() };

// ---- helpers ----
function readableName(obj) {
  let o = obj;
  while (o && !o.name) o = o.parent;
  return (o ? o.name : "part").replace(/\.\d+$/, "");
}

let toastTimer = null;
function toast(msg) {
  toastEl.textContent = msg;
  toastEl.classList.remove("hidden");
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => toastEl.classList.add("hidden"), 2600);
}

function resize() {
  const w = holder.clientWidth || 1;
  const h = holder.clientHeight || 1;
  renderer.setSize(w, h, false);
  camera.aspect = w / h;
  camera.updateProjectionMatrix();
}

// ---- load ----
function loadModel() {
  errorEl.classList.add("hidden");
  loadingEl.classList.remove("hidden");

  new GLTFLoader().load(
    MODEL_URL,
    (gltf) => {
      root = gltf.scene;
      scene.add(root);

      // store original materials; everything keeps its natural colours
      root.traverse((o) => {
        if (o.isMesh) o.userData.origMat = o.material;
      });

      buildChamberMaps();
      frameModel();
      loadingEl.classList.add("hidden");
      resize();
    },
    undefined,
    (err) => {
      console.error(err);
      loadingEl.classList.add("hidden");
      errorMsg.textContent =
        "The model could not be loaded. Make sure you opened this page " +
        "through a local server (not file://) and that the GLB exists.";
      errorEl.classList.remove("hidden");
    }
  );
}

function buildChamberMaps() {
  meshToChamber.clear();
  chamberMeshes.clear();
  for (const ch of chambers) {
    const list = [];
    for (const nodeName of ch.nodes) {
      const obj = root.getObjectByName(nodeName);
      if (!obj) {
        console.warn(`[heart-explorer] node not found in model: "${nodeName}"`);
        continue;
      }
      obj.traverse((o) => {
        if (o.isMesh) {
          list.push(o);
          meshToChamber.set(o, ch.key);
        }
      });
    }
    chamberMeshes.set(ch.key, list);
  }
}

function frameModel() {
  const box = new THREE.Box3().setFromObject(root);
  const size = box.getSize(new THREE.Vector3());
  const center = box.getCenter(new THREE.Vector3());
  const maxDim = Math.max(size.x, size.y, size.z) || 1;

  camera.near = maxDim / 100;
  camera.far = maxDim * 100;
  const fitDist =
    maxDim / (2 * Math.tan(THREE.MathUtils.degToRad(camera.fov / 2)));
  // slightly front + above so the heart fills the view (not tiny / cropped)
  camera.position.set(
    center.x,
    center.y + size.y * 0.12,
    center.z + fitDist * 1.6
  );
  camera.updateProjectionMatrix();
  controls.target.copy(center);
  controls.update();

  initialCam.pos.copy(camera.position);
  initialCam.target.copy(center);
}

// ---- selection / highlight ----
function clearHighlight() {
  for (const m of highlighted) m.material = m.userData.origMat;
  highlighted.clear();
}

function selectChamber(key) {
  const ch = chambers.find((c) => c.key === key);
  if (!ch) return;
  clearHighlight();
  currentKey = key;

  for (const m of chamberMeshes.get(key) || []) {
    if (m.visible) {
      m.material = highlightMat;
      highlighted.add(m);
    }
  }
  renderInfo(ch);
  setActiveButton(key);
  focusBtn.disabled = false;
  hideBtn.disabled = false;
}

function setActiveButton(key) {
  chamberListEl.querySelectorAll(".chamber-btn").forEach((b) => {
    b.classList.toggle("active", b.dataset.key === key);
  });
}

function renderInfo(ch) {
  const sources = ch.sources
    .map((s) => `<a href="${s.url}" target="_blank" rel="noopener">${s.title}</a>`)
    .join("");
  infoCardEl.innerHTML = `
    <div class="info-title"><span class="abbr">${ch.abbr}</span><h3>${ch.name}</h3></div>
    <p>${ch.description}</p>
    <div class="info-row"><span class="label">Receives blood from:</span> ${ch.receivesFrom}</div>
    <div class="info-row"><span class="label">Sends blood to:</span> ${ch.sendsTo}</div>
    <p class="key-point"><strong>Key point:</strong> ${ch.keyPoint}</p>
    <div class="info-sources"><span class="label">Sources:</span>${sources}</div>
  `;
}

// ---- hide / show / reset ----
function hideSelected() {
  if (!currentKey) return;
  const meshes = chamberMeshes.get(currentKey) || [];
  for (const m of meshes) {
    m.material = m.userData.origMat; // restore before hiding
    m.visible = false;
    highlighted.delete(m);
  }
  hiddenChambers.set(currentKey, meshes);
  renderHiddenList();
  // clear selection (the part is no longer visible)
  currentKey = null;
  setActiveButton(null);
  infoCardEl.innerHTML = '<p class="placeholder">Select a chamber to see details.</p>';
  focusBtn.disabled = true;
  hideBtn.disabled = true;
}

function showChamber(key) {
  for (const m of chamberMeshes.get(key) || []) m.visible = true;
  hiddenChambers.delete(key);
  renderHiddenList();
}

function showAll() {
  if (root) root.traverse((o) => { if (o.isMesh) o.visible = true; });
  hiddenChambers.clear();
  renderHiddenList();
}

function renderHiddenList() {
  if (hiddenChambers.size === 0) {
    hiddenWrap.classList.add("hidden");
    hiddenListEl.innerHTML = "";
    return;
  }
  hiddenWrap.classList.remove("hidden");
  hiddenListEl.innerHTML = "";
  for (const key of hiddenChambers.keys()) {
    const ch = chambers.find((c) => c.key === key);
    const row = document.createElement("div");
    row.className = "hidden-row";
    row.innerHTML = `<span>${ch.abbr} — ${ch.name}</span>`;
    const btn = document.createElement("button");
    btn.className = "btn";
    btn.textContent = "Show";
    btn.onclick = () => showChamber(key);
    row.appendChild(btn);
    hiddenListEl.appendChild(row);
  }
}

function resetView() {
  showAll();
  clearHighlight();
  currentKey = null;
  setActiveButton(null);
  infoCardEl.innerHTML = '<p class="placeholder">Select a chamber to see details.</p>';
  focusBtn.disabled = true;
  hideBtn.disabled = true;
  tweenCamera(initialCam.pos, initialCam.target);
}

// ---- focus (smooth camera move toward the selected chamber) ----
let tween = null;
function tweenCamera(toPos, toTarget, dur = 600) {
  tween = {
    fromPos: camera.position.clone(),
    toPos: toPos.clone(),
    fromTarget: controls.target.clone(),
    toTarget: toTarget.clone(),
    start: performance.now(),
    dur,
  };
}
function focusSelected() {
  if (!currentKey) return;
  const meshes = (chamberMeshes.get(currentKey) || []).filter((m) => m.visible);
  if (meshes.length === 0) return;
  const box = new THREE.Box3();
  meshes.forEach((m) => box.expandByObject(m));
  const size = box.getSize(new THREE.Vector3());
  const center = box.getCenter(new THREE.Vector3());
  const maxDim = Math.max(size.x, size.y, size.z) || 1;
  const fitDist =
    maxDim / (2 * Math.tan(THREE.MathUtils.degToRad(camera.fov / 2)));
  const dirVec = camera.position.clone().sub(controls.target).normalize();
  const toPos = center.clone().add(dirVec.multiplyScalar(fitDist * 2.2));
  tweenCamera(toPos, center);
  toast("Focused on the selected chamber (walls are not cut away).");
}

// ---- click vs drag (don't treat an orbit drag as a selection click) ----
const raycaster = new THREE.Raycaster();
const ndc = new THREE.Vector2();
let down = null;

renderer.domElement.addEventListener("pointerdown", (e) => {
  down = { x: e.clientX, y: e.clientY, t: performance.now() };
});
renderer.domElement.addEventListener("pointerup", (e) => {
  if (!down || !root) return;
  const moved = Math.hypot(e.clientX - down.x, e.clientY - down.y);
  const dt = performance.now() - down.t;
  down = null;
  if (moved > 6 || dt > 500) return; // it was a drag (orbit), not a click

  const rect = renderer.domElement.getBoundingClientRect();
  ndc.x = ((e.clientX - rect.left) / rect.width) * 2 - 1;
  ndc.y = -((e.clientY - rect.top) / rect.height) * 2 + 1;
  raycaster.setFromCamera(ndc, camera);
  const hits = raycaster.intersectObject(root, true).filter((h) => h.object.visible);
  if (hits.length === 0) return;
  const hit = hits[0].object;
  const key = meshToChamber.get(hit);
  if (key) selectChamber(key);
  else toast(`${readableName(hit)} — not one of the four chambers.`);
});

// ---- chamber list buttons ----
for (const ch of chambers) {
  const btn = document.createElement("button");
  btn.className = "chamber-btn";
  btn.dataset.key = ch.key;
  btn.innerHTML = `<span class="abbr">${ch.abbr}</span><span>${ch.name}</span>`;
  btn.onclick = () => selectChamber(ch.key);
  chamberListEl.appendChild(btn);
}

// ---- sources & credits modal ----
function buildSourcesModal() {
  const uniq = new Map();
  chambers.forEach((c) => c.sources.forEach((s) => uniq.set(s.url, s)));
  const eduList = [...uniq.values()]
    .map((s) => `<li><a href="${s.url}" target="_blank" rel="noopener">${s.title}</a></li>`)
    .join("");
  sourcesBody.innerHTML = `
    <h3>Educational sources</h3>
    <ul>${eduList}</ul>
    <p class="note">Content is summarised in our own words and has not been medically reviewed.</p>
    <h3>3D model credits</h3>
    <ul>
      <li><strong>File:</strong> ${modelCredits.file}</li>
      <li><strong>Likely source:</strong>
        <a href="${modelCredits.likelySourceUrl}" target="_blank" rel="noopener">${modelCredits.likelySource}</a></li>
      <li><strong>License:</strong> ${modelCredits.license}</li>
      <li><strong>Modifications:</strong> ${modelCredits.modifications}</li>
    </ul>
    <p class="note"><strong>Missing attribution:</strong> ${modelCredits.missing}</p>
  `;
}
sourcesBtn.onclick = () => { buildSourcesModal(); sourcesModal.classList.remove("hidden"); };
sourcesClose.onclick = () => sourcesModal.classList.add("hidden");
sourcesModal.addEventListener("click", (e) => {
  if (e.target === sourcesModal) sourcesModal.classList.add("hidden");
});

// ---- wire controls ----
focusBtn.onclick = focusSelected;
hideBtn.onclick = hideSelected;
showAllBtn.onclick = showAll;
resetBtn.onclick = resetView;
retryBtn.onclick = loadModel;
window.addEventListener("resize", resize);

// ---- render loop ----
function animate() {
  requestAnimationFrame(animate);
  if (tween) {
    const k = Math.min((performance.now() - tween.start) / tween.dur, 1);
    const e = 1 - Math.pow(1 - k, 3); // easeOutCubic
    camera.position.lerpVectors(tween.fromPos, tween.toPos, e);
    controls.target.lerpVectors(tween.fromTarget, tween.toTarget, e);
    if (k >= 1) tween = null;
  }
  controls.update();
  renderer.render(scene, camera);
}

resize();
animate();
loadModel();
