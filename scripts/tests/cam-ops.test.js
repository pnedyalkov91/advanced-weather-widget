'use strict';
// Unit tests for contents/ui/js/core/camOps.js, a QML ".pragma library" file:
// loaded here without its pragma line, with the applier written the same
// way as contents/scripts/my-webcams-ops.py.
// Run: node --test scripts/tests/*.test.js
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const src = fs.readFileSync(path.join(__dirname, '../../contents/ui/js/core/camOps.js'), 'utf8')
  .replace(/^\.pragma library$/m, '');
const U = {};
vm.runInNewContext(src, U);

// The same steps as my-webcams-ops.py.
function apply(list, ops) {
  const out = list.slice();
  ops.forEach((o) => {
    if (o.op === 'del') out.splice(o.i, 1);
    else if (o.op === 'ins') out.splice(o.i, 0, o.cam);
    else if (o.op === 'set') out[o.i] = o.cam;
  });
  return out;
}
// Objects of the vm context have another prototype: compared as JSON.
const J = (v) => JSON.parse(JSON.stringify(v));
const cam = (n) => ({ lon: n, lat: n, name: 'c' + n, url: 'https://a.org/' + n });
const many = Array.from({ length: 6000 }, (_, i) => cam(i));

test('one camera added at the end: one small step', () => {
  const next = many.concat([cam(9999)]);
  const ops = J(U.camOps(many, next));
  assert.deepEqual(ops, [{ op: 'ins', i: 6000, cam: cam(9999) }]);
  assert.deepEqual(apply(many, ops), next);
});

test('one camera removed or changed in the middle', () => {
  const gone = many.slice(0, 10).concat(many.slice(11));
  assert.deepEqual(J(U.camOps(many, gone)), [{ op: 'del', i: 10, url: 'https://a.org/10' }]);
  const edited = many.slice();
  edited[42] = Object.assign({}, cam(42), { name: 'renamed' });
  const ops = J(U.camOps(many, edited));
  assert.deepEqual(ops, [{ op: 'set', i: 42, url: 'https://a.org/42', cam: edited[42] }]);
  assert.ok(JSON.stringify(ops).length < 200);
});

test('anything else still gives the new list', () => {
  const pairs = [[[], [cam(1), cam(2)]], [[cam(1), cam(2)], []], [[cam(1), cam(2), cam(3)], [cam(3), cam(1)]],
    [[cam(1)], [cam(1)]], [[cam(1), cam(1)], [cam(1)]]];
  pairs.forEach(([a, b]) => assert.deepEqual(apply(a, U.camOps(a, b)), b));
});

test('a camera as the map sends it back is the same camera', () => {
  const file = [{ url: 'https://a.org/1', lat: 1, lon: 2, name: 'x'.repeat(90), extra: 1, ct: 'eu', co: 'France', at: [2, 1] }];
  const map = [{ lon: 2, lat: 1, name: 'x'.repeat(80), url: 'https://a.org/1', ct: 'eu', co: 'France', at: [2, 1] }];
  assert.deepEqual(J(U.camOps(file, map)), []);
  assert.deepEqual(J(U.camOps(file, map.concat([cam(5)]))), [{ op: 'ins', i: 1, cam: cam(5) }]);
});
