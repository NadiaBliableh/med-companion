const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const vm = require('node:vm');

const assets = path.resolve(__dirname, '../web/heart_explorer');
const html = fs.readFileSync(path.join(assets, 'heart-natural-separated.html'), 'utf8');
const start = html.indexOf('      viewData(){');
const end = html.indexOf('      _meshesFor(', start);
const views = vm.runInNewContext(`({${html.slice(start, end)}}).viewData()`);
const glb = fs.readFileSync(path.join(assets, 'heart-natural.glb'));
const model = JSON.parse(glb.toString('utf8', 20, 20 + glb.readUInt32LE(12)));
const meshNames = new Set(model.nodes.filter(node => node.mesh !== undefined)
  .map(node => node.name.toLowerCase()));

test('focused chambers have eight directed routes backed by the shipped GLB meshes', () => {
  const expectations = {
    right_atrium: [false, ['superior vena cava', 'coronary sinus'], ['right ventricle']],
    right_ventricle: [false, ['right atrium'], ['bifurcation of pulmonary trunk']],
    left_atrium: [true, ['left inferior pulmonary vein', 'left superior pulmonary vein',
      'right inferior pulmonary vein', 'right superior pulmonary vein'], ['left ventricle']],
    left_ventricle: [true, ['left atrium'], ['aortic arch']],
  };
  for (const [id, [oxygenRich, sources, destinations]] of Object.entries(expectations)) {
    const view = views[id];
    const chamber = id.replaceAll('_', ' ');
    assert.equal(view.oxygenRich, oxygenRich);
    assert.deepEqual(Array.from(view.meshes), [chamber]);
    assert.deepEqual(Array.from(view.receives.paths, route => route[0]), sources);
    assert.deepEqual(Array.from(view.sends.paths, route => route.at(-1)), destinations);
    for (const route of view.receives.paths) assert.equal(route.at(-1), chamber);
    for (const route of view.sends.paths) assert.equal(route[0], chamber);
    for (const name of view.receives.paths.concat(view.sends.paths).flat(2)) {
      assert.ok(meshNames.has(name), `Missing model mesh: ${name}`);
    }
  }
  assert.equal(meshNames.has('inferior vena cava'), false);
  assert.match(views.right_atrium.receives.note, /inferior vena cava is not present/);
});
