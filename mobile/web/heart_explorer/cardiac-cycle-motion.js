/* Lesson 04 uses the existing anatomical model and the shared annulus motion.
 * Chamber activity is an emissive pulse. The asset has no bound myocardium rig.
 */
class CardiacCycleMotion {
  constructor(three, viewer, names, fit) {
    this.viewer = viewer;
    this.fit = fit;
    this.rest = new Map();
    this.routes = [];
    this.group = new three.Group();
    const exact = id => viewer.all.filter(mesh =>
      names[id].includes(viewer._name(mesh).toLowerCase()));
    const definitions = [
      ['right_atrium', 'tricuspid', 'right_ventricle', '#59bcff', true],
      ['left_atrium', 'mitral', 'left_ventricle', '#ff8e9c', true],
      ['right_ventricle', 'pulmonary_valve', 'pulmonary_arteries', '#59bcff', false],
      ['left_ventricle', 'aortic_valve', 'aorta', '#ff8e9c', false],
    ];
    for (const [from, valve, to, color, inlet] of definitions) {
      const start = exact(from), leaflets = exact(valve);
      const end = exact(to).filter(mesh => {
        const name = viewer._name(mesh).toLowerCase();
        return to === 'aorta' ? name === 'ascending aorta' :
          to === 'pulmonary_arteries' ? name === 'pulmonary trunk' : true;
      });
      if (![start, leaflets, end].every(group => group.length)) continue;
      const centers = [start, leaflets, end].map(group => viewer._worldCenter(group));
      const motion = new ValveLeafletMotion(three, leaflets, centers[0], centers[2], centers[1]);
      const path = new three.CatmullRomCurve3(centers, false, 'catmullrom', .2);
      const dots = Array.from({length: 3}, () => {
        const dot = new three.Mesh(new three.SphereGeometry(.009, 8, 6),
          new three.MeshBasicMaterial({color, depthTest: false, depthWrite: false, toneMapped: false}));
        dot.renderOrder = 10;
        this.group.add(dot);
        return dot;
      });
      this.routes.push({inlet, motion, path, dots});
    }
    this.atria = [...exact('right_atrium'), ...exact('left_atrium')];
    this.ventricles = [...exact('right_ventricle'), ...exact('left_ventricle')];
    this.primary = new Set(Object.keys(names).flatMap(exact));
    for (const mesh of viewer.all) {
      this.rest.set(mesh, {material: mesh.material, visible: mesh.visible});
      mesh.material = mesh.material.clone();
    }
    viewer.el.sceneEl.object3D.add(this.group);
  }

  update(state) {
    if (!Number.isFinite(state.progress)) return;
    const progress = Math.max(0, Math.min(1, state.progress));
    const active = state.atria ? this.atria : state.ventricles ? this.ventricles : [];
    const key = JSON.stringify([state.exposed, state.atria, state.ventricles]);
    if (key !== this.selection) {
      this.selection = key;
      for (const [mesh, rest] of this.rest) {
        const isActive = active.includes(mesh);
        const dim = state.exposed && !isActive;
        mesh.visible = rest.visible && (!dim || this.primary.has(mesh));
        mesh.material.transparent = dim || rest.material.transparent;
        mesh.material.opacity = dim ? .26 : rest.material.opacity;
        mesh.material.depthWrite = dim ? false : rest.material.depthWrite;
        mesh.material.emissive?.copy(rest.material.emissive);
      }
    }
    for (const mesh of active) {
      mesh.material.emissive?.setRGB(0, .18 + .26 * Math.sin(Math.PI * progress), .26);
    }
    const reset = this.geometryRevision !== state.geometryRevision && this.geometryRevision !== undefined;
    this.geometryRevision = state.geometryRevision;
    for (const route of this.routes) {
      const open = route.inlet ? state.avOpen === true : state.outflowOpen === true;
      // Evaluate the selected pose directly so chart scrubbing and the heart agree.
      route.motion.setOpening(!reset && open ? .73 : 0);
      for (const [i, dot] of route.dots.entries()) {
        dot.visible = !reset && open;
        if (dot.visible) route.path.getPoint((progress + i / 3) % 1, dot.position);
      }
    }
    if (reset) {
      for (const mesh of active) mesh.material.emissive?.copy(this.rest.get(mesh).material.emissive);
    }
    if (this.cameraRevision !== state.cameraRevision) {
      this.cameraRevision = state.cameraRevision;
      // Keep the whole heart in frame. Focus changes the viewing angle.
      this.fit(this.viewer, [], true);
      const move = this.viewer._valveCameraMove;
      if (move && state.focus) {
        const distance = move.target.distanceTo(move.position);
        move.position.set(.24, .11, 1).normalize().multiplyScalar(distance * 1.09).add(move.target);
      }
      if (move && state.reducedMotion) move.time = 330;
    }
    this.phase = state.phase;
  }

  dispose() {
    for (const route of this.routes) route.motion.dispose();
    for (const [mesh, rest] of this.rest) {
      mesh.material.dispose();
      mesh.material = rest.material;
      mesh.visible = rest.visible;
    }
    this.group.removeFromParent();
    for (const dot of this.group.children) {
      dot.geometry.dispose();
      dot.material.dispose();
    }
  }
}
