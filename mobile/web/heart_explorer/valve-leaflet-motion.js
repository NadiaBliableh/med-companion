/* Runtime teaching deformation. The GLB supplies geometry, not annulus markers or animation. */
class ValveLeafletMotion {
  constructor(three, meshes, upstream, downstream, center) {
    const T = three;
    const forward = downstream.clone().sub(upstream).normalize();
    const midpoint = upstream.clone().lerp(downstream, .5);
    this.amount = 0;
    this.target = 0;
    this.parts = meshes.map(mesh => {
      mesh.updateWorldMatrix(true, false);
      const world = mesh.matrixWorld.clone();
      const inverse = world.clone().invert();
      const original = mesh.geometry;
      const shape = original.clone();
      const positions = shape.attributes.position;
      const vertices = Array.from({length: positions.count}, (_, i) =>
        new T.Vector3().fromBufferAttribute(positions, i).applyMatrix4(world));
      const average = vertices.reduce((sum, point) => sum.add(point), new T.Vector3()).multiplyScalar(1 / vertices.length);
      // A single available leaflet cannot establish an annulus center.
      // Estimate its radial axis from the inlet/outlet centerline instead.
      const radial = average.clone().sub(meshes.length > 1 ? center : midpoint);
      radial.addScaledVector(forward, -radial.dot(forward));
      if (radial.lengthSq() < 1e-8) radial.crossVectors(forward,
        Math.abs(forward.y) < .9 ? new T.Vector3(0, 1, 0) : new T.Vector3(1, 0, 0));
      radial.normalize();
      const tangential = new T.Vector3().crossVectors(forward, radial).normalize();
      const radialCoordinates = vertices.map(point => point.clone().sub(average).dot(radial));
      const min = Math.min(...radialCoordinates);
      const max = Math.max(...radialCoordinates);
      const width = Math.max(.0001, max - min);
      const hinge = new T.Vector3();
      let count = 0;
      vertices.forEach((point, index) => {
        if (radialCoordinates[index] >= max - width * .18) { hinge.add(point); count++; }
      });
      hinge.multiplyScalar(1 / count);
      const weights = radialCoordinates.map(radius => {
        const t = Math.min(1, Math.max(0, (max - width * .18 - radius) / (width * .72)));
        return t * t * (3 - 2 * t);
      });
      mesh.geometry = shape;
      return {mesh, original, shape, positions, vertices, inverse, hinge, tangential, weights, scratch: new T.Vector3()};
    });
  }

  tick(milliseconds) {
    const difference = this.target - this.amount;
    if (difference === 0) return;
    this.amount = Math.abs(difference) < .002 ? this.target :
      this.amount + difference * (1 - Math.exp(-Math.min(milliseconds, 50) / 80));
    this.renderPose();
  }

  setOpening(amount) {
    if (this.amount === amount) return;
    this.amount = amount;
    this.renderPose();
  }

  renderPose() {
    for (const part of this.parts) {
      const {vertices, hinge, tangential, weights, inverse, positions, scratch, shape, original} = part;
      if (this.amount === 0) positions.copyArray(original.attributes.position.array);
      else vertices.forEach((point, index) => {
        scratch.copy(point).sub(hinge).applyAxisAngle(tangential, this.amount * weights[index] * 1.9)
          .add(hinge).applyMatrix4(inverse);
        positions.setXYZ(index, scratch.x, scratch.y, scratch.z);
      });
      positions.needsUpdate = true;
      shape.computeVertexNormals();
      shape.computeBoundingSphere();
    }
  }

  dispose() {
    for (const {mesh, original, shape} of this.parts) {
      mesh.geometry = original;
      shape.dispose();
    }
  }
}
