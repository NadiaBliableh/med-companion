// Shows the inside of one patient as a floating model in an existing three.js scene (normal screen or VR).
// Units are metres, real size, origin at the centre of the organ, +Y up, +Z is the patient's front.
// THREE is passed in so the page keeps one copy of the library. No decoder is needed for the .glb.
export function createInsidePatient(THREE, gltf) {
  const group = gltf.scene, part = {};
  for (const n of ['organ', 'part', 'bones', 'around', 'area', 'mark']) {
    part[n] = group.getObjectByName(n);
    if (!part[n]) throw new Error('inside patient model: missing part ' + n);
    part[n].material = part[n].material.clone();
    part[n].frustumCulled = false;
  }
  part.organ.renderOrder = 0; part.part.renderOrder = 1; part.area.renderOrder = 2;
  part.around.renderOrder = 4; part.bones.renderOrder = 5;
  // The mark can sit partly behind another part, so it is drawn on top, with a white ring around it.
  const dot = part.mark, ring = new THREE.Mesh(dot.geometry, new THREE.MeshBasicMaterial({ color: '#FFFFFF' }));
  dot.geometry.computeBoundingSphere();
  ring.position.copy(dot.geometry.boundingSphere.center).multiplyScalar(-0.4); ring.scale.setScalar(1.4);
  dot.add(ring); ring.renderOrder = 10; dot.renderOrder = 11;
  for (const m of [ring.material, dot.material]) { m.depthTest = false; m.depthWrite = false; m.transparent = true }
  let step = 0;
  function setStep(i) {              // step 0: the marked part. Steps 1 and later: the area around it is shown too.
    step = i;
    part.area.visible = i > 0;
    const m = part.part.material;
    m.vertexColors = i > 0; m.color.set(i > 0 ? '#FFFFFF' : '#C81414'); m.needsUpdate = true;
  }
  function update(t) {               // t in seconds: a soft pulse on the mark only. Skip it for reduced motion.
    const b = part.mark, s = 1 + 0.12 * Math.sin(t * 3);
    if (!b.userData.c) { b.geometry.computeBoundingSphere(); b.userData.c = b.geometry.boundingSphere.center.clone(); b.userData.p = b.position.clone(); b.userData.s = b.scale.x }
    b.scale.setScalar(b.userData.s * s);
    b.position.copy(b.userData.p).addScaledVector(b.userData.c, b.userData.s * (1 - s));
  }
  function dispose() { group.removeFromParent(); ring.material.dispose(); for (const n in part) { part[n].geometry.dispose(); part[n].material.dispose() } }
  setStep(0);
  return { group, setStep, update, dispose, get step() { return step } };
}
