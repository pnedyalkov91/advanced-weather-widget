'use strict';
// Unit tests for contents/ui/providers/mapProviders.js, a QML ".pragma
// library" file: loaded here without its pragma line.
// Run: node --test scripts/tests/*.test.js
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const src = fs.readFileSync(path.join(__dirname, '../../contents/ui/providers/mapProviders.js'), 'utf8')
  .replace(/^\.pragma library$/m, '');
const P = {};
vm.runInNewContext(src, P);

test('every background offered has its definition, and the other way round', () => {
  const offered = Array.from(P.MAP_BACKGROUND_ORDER).filter((id) => id !== P.AUTO_MAP_BACKGROUND);
  assert.deepEqual(offered.sort(), Array.from(Object.keys(P.MAP_BACKGROUNDS)).sort());
});

test('the VersaTiles satellite is offered, built by its own style builder', () => {
  assert.ok(P.MAP_BACKGROUND_ORDER.includes('versatiles-satellite'));
  assert.equal(P.normalizeMapBackground('versatiles-satellite'), 'versatiles-satellite');
  const sat = P.resolveMapBackground('versatiles-satellite');
  assert.equal(sat.versatiles.builder, 'satellite');
  assert.equal(sat.dark, true);
});

test('a background taken out turns into its replacement, an unknown one into the default', () => {
  assert.equal(P.normalizeMapBackground('cyclosm'), 'cyclosm-vector');
  assert.equal(P.normalizeMapBackground('no-such-map'), P.DEFAULT_MAP_BACKGROUND);
  assert.equal(P.normalizeMapBackground(''), P.AUTO_MAP_BACKGROUND);
});
