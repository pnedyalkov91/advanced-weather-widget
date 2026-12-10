'use strict';
// Unit tests for contents/ui/map/mapProviders.js, a QML ".pragma
// library" file: loaded here by loadQmlJs.js (no pragma line).
// Run: node --test scripts/tests/*.test.js
const test = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const { loadQmlJs } = require('./loadQmlJs.js');

const P = loadQmlJs(path.join(__dirname, '../../contents/ui/map/mapProviders.js'));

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
