/*
 * Copyright 2026 rcspam
 *
 * This program is free software; you can redistribute it and/or
 * modify it under the terms of the GNU General Public License as
 * published by the Free Software Foundation; either version 2 of
 * the License, or (at your option) any later version.
 *
 * SPDX-License-Identifier: GPL-2.0-or-later
 */

'use strict';
// Unit tests for ICON on its native grid (glue-native.js) and its reading
// through the open-data loader (glue-wind-open.js).
// Run: node --test scripts/librewxr-map-src/tests/*.test.js
const test = require('node:test');
const assert = require('node:assert/strict');
global.WidgetGrids = require('../glue-grids.js');
const N = require('../glue-native.js');
const WidgetOpenData = require('../glue-wind-open.js');

const D2 = WidgetGrids.of('dwd_icon_d2');
const COORDS = 'https://openmeteo.s3.amazonaws.com/data/dwd_icon_d2_native/static/coordinates.om';
const quiet = async (fn) => {
  const log = console.log, warn = console.warn;
  console.log = () => {}; console.warn = () => {};
  try { return await fn(); } finally { console.log = log; console.warn = warn; }
};

test('folder: ICON-D2 and ICON-EU read from their native folders, the others from their own', () => {
  assert.equal(N.folder('dwd_icon_d2'), 'dwd_icon_d2_native');
  assert.equal(N.folder('dwd_icon_eu'), 'dwd_icon_eu_native');
  assert.equal(N.folder('meteofrance_arome_france0025'), 'meteofrance_arome_france0025');
  assert.equal(N.folder('ecmwf_ifs025'), 'ecmwf_ifs025');
});

test('modelOfUrl: a file of a native folder names its model, any other file none', () => {
  assert.equal(N.modelOfUrl('b/dwd_icon_d2_native/2026/12/02/1200Z/2026-12-02T1500.om'), 'dwd_icon_d2');
  assert.equal(N.modelOfUrl('https://x/data/dwd_icon_eu_native/static/HSURF.om'), 'dwd_icon_eu');
  assert.equal(N.modelOfUrl('b/dwd_icon_d2/2026/11/30/1500Z/2026-11-30T1500.om'), null);
  assert.equal(N.modelOfUrl('b/ecmwf_ifs025/2026/12/02/1200Z/2026-12-02T1500.om'), null);
});

test('coordsUrl and target: the cell centres, and the old regular grids', () => {
  assert.equal(N.coordsUrl('dwd_icon_d2'), COORDS);
  assert.equal(N.target('dwd_icon_d2'), D2);
  const eu = N.target('dwd_icon_eu');
  assert.deepEqual([eu.nx, eu.ny, eu.x0, eu.y0, eu.dx], [1377, 657, -23.5, 29.5, 0.0625]);
  assert.equal(N.target('meteofrance_arome_france0025'), null);
});

test('URLs of the loader and the animation go to the native folder', () => {
  const A = require('../glue-anim.js');
  const latest = { reference_time: '2026-12-02T12:00:00Z', valid_times: ['2026-12-02T15:00Z'] };
  assert.equal(WidgetOpenData.fileUrl(latest, 'dwd_icon_d2', Date.parse('2026-12-02T15:00:00Z'), 'b/').url,
    'b/dwd_icon_d2_native/2026/12/02/1200Z/2026-12-02T1500.om');
  assert.equal(WidgetOpenData.SURFACE_URL('dwd_icon_d2'), 'https://openmeteo.s3.amazonaws.com/data/dwd_icon_d2_native/static/HSURF.om');
  assert.equal(A.frameUrl(Date.parse('2026-12-02T15:00:00Z'), Date.parse('2026-12-02T12:00:00Z'), 'dwd_icon_d2', 'b/'),
    'b/dwd_icon_d2_native/2026/12/02/1200Z/2026-12-02T1500.om');
  assert.equal(A.frameUrl(Date.parse('2026-12-02T15:00:00Z'), Date.parse('2026-12-02T12:00:00Z'), 'ecmwf_ifs025', 'b/'),
    'b/ecmwf_ifs025/2026/12/02/1200Z/2026-12-02T1500.om');
});

// A 4 x 3 grid of 1 degree from 10N 20E: rows south to north.
const SMALL = WidgetGrids.latlon({ nx: 4, ny: 3, south: 10, west: 20, dLon: 1, dLat: 1 });

test('buildIndex: each point takes its nearest cell, none farther than maxDeg', () => {
  // Cells near points (0,0), (1,2) and (2,3); one with no position.
  const lat = Float32Array.from([10.1, 11.05, 12, NaN]), lon = Float32Array.from([20.1, 22, 23.2, 21]);
  const idx = N.buildIndex(lat, lon, SMALL, 0.5);
  assert.equal(idx.length, 12);
  assert.equal(idx[0], 0);                 // row 0, col 0
  assert.equal(idx[1 * 4 + 2], 1);         // row 1, col 2
  assert.equal(idx[2 * 4 + 3], 2);         // row 2, col 3 (0.2 deg of longitude away)
  assert.equal(idx[1], -1);                // nothing within 0.5 deg
  assert.equal(idx.filter((i) => i >= 0).length, 3);
});

test('buildIndex: longitudes count for their cosine', () => {
  // At 60N, 0.8 deg of longitude is 0.4 deg of distance.
  const g = WidgetGrids.latlon({ nx: 1, ny: 1, south: 60, west: 0, dLon: 1, dLat: 1 });
  assert.equal(N.buildIndex(Float32Array.from([60]), Float32Array.from([0.8]), g, 0.45)[0], 0);
  assert.equal(N.buildIndex(Float32Array.from([60.5]), Float32Array.from([0]), g, 0.45)[0], -1);
  // The nearer of two: 0.3 deg north beats 0.5 deg east (0.25 of distance).
  assert.equal(N.buildIndex(Float32Array.from([60.3, 60]), Float32Array.from([0, 0.5]), g, 1)[0], 1);
});

test('buildIndex: no cell at all leaves every point out', () => {
  assert.ok(N.buildIndex(new Float32Array(0), new Float32Array(0), SMALL, 1).every((i) => i === -1));
});

test('remap: the cell of each point, NaN where none; the sea of the ground height to NaN', () => {
  const idx = Int32Array.from([2, -1, 0, 1]);
  assert.deepEqual(Array.from(N.remap(Float32Array.from([5, NaN, 7]), idx)), [7, NaN, 5, NaN]);
  const h = Float32Array.from([-999, 320, 12]);
  assert.deepEqual(Array.from(N.remap(h, idx, true)), [12, NaN, NaN, 320]);
  assert.deepEqual(Array.from(N.remap(h, idx, false)), [12, NaN, -999, 320]);
});

test('versionOf: the ETag first, else the size', () => {
  const h = (o) => ({ get: (k) => o[k] || null });
  assert.equal(N.versionOf(h({ etag: '"ab"', 'content-length': '9' })), 'etag:"ab"');
  assert.equal(N.versionOf(h({ 'content-length': '9' })), 'size:9');
  assert.equal(N.versionOf(h({})), null);
});

/** Open-Meteo's reader stand-in for coordinates.om: cells at lat[i], lon[i]. */
function coordsReader(lat, lon) {
  const v = (name, d) => ({ getName: () => name, getDimensions: () => [1, d.length], read: async () => Float32Array.from(d) });
  return { OmDataType: { FloatArray: 20 }, OmFileReader: { create: async () => {
    const kids = [v('lat', lat), v('lon', lon), v('created_at', [])];
    return { numberOfChildren: () => kids.length, getChild: async (i) => kids[i] };
  } } };
}

/** fetch() of coordinates.om: HEAD with etag, GET with bytes; calls counted. */
function coordsFetch(etag, opts = {}) {
  const calls = { head: 0, get: 0 };
  const fn = async (url, init = {}) => {
    if (url !== COORDS) throw new Error('unexpected ' + url);
    if (init.method === 'HEAD') {
      calls.head++;
      if (opts.headFails) return { ok: false, status: 404, headers: { get: () => null } };
      return { ok: true, status: 200, headers: { get: (k) => (k === 'etag' ? etag : k === 'content-length' ? '3257656' : null) } };
    }
    calls.get++;
    return { ok: true, status: 200, arrayBuffer: async () => new ArrayBuffer(8) };
  };
  return { fn, calls };
}

function memStore() {
  const m = new Map();
  return { m, get: async (k) => m.get(k) || null, put: async (k, v) => { m.set(k, v); }, keys: async () => [...m.keys()], del: async (ks) => ks.forEach((k) => m.delete(k)) };
}

// Two cells: one on D2's south-west point, one on the point next to it.
const LAT = [D2.y0, D2.y0], LON = [D2.x0, D2.x0 + D2.dx];

test('tableFor: read once a page, kept in the store under the ETag of coordinates.om', async () => {
  N.reset();
  const store = memStore(), f = coordsFetch('"v1"');
  const opts = { fetch: f.fn, importReader: async () => coordsReader(LAT, LON), store };
  const t = await quiet(() => N.tableFor('dwd_icon_d2', opts));
  assert.deepEqual([t.cells, t.nx, t.ny, t.index.length], [2, D2.nx, D2.ny, D2.nx * D2.ny]);
  assert.deepEqual([t.index[0], t.index[1], t.index[2], t.index[5]], [0, 1, 1, -1]);   // col 2 is 0.02 deg away: in; col 5, 0.06: out
  assert.equal(await N.tableFor('dwd_icon_d2', opts), t);     // the same, no new request
  assert.deepEqual(f.calls, { head: 1, get: 1 });
  await new Promise((r) => setTimeout(r, 0));
  assert.deepEqual([...store.m.keys()], ['native:dwd_icon_d2:etag:"v1"']);
  // Next page load: HEAD only, the table from the store.
  N.reset();
  const g = coordsFetch('"v1"');
  const t2 = await quiet(() => N.tableFor('dwd_icon_d2', { fetch: g.fn, importReader: async () => assert.fail('read again'), store }));
  assert.deepEqual(g.calls, { head: 1, get: 0 });
  assert.deepEqual([t2.index[0], t2.index[1], t2.index[2], t2.index[5]], [0, 1, 1, -1]);
});

test('tableFor: a new coordinates.om (another ETag) is read again, the old table let go', async () => {
  N.reset();
  const store = memStore();
  await store.put('native:dwd_icon_d2:etag:"v1"', { cells: 2, index: new Int32Array(D2.nx * D2.ny).fill(0) });
  const f = coordsFetch('"v2"');
  const t = await quiet(() => N.tableFor('dwd_icon_d2', { fetch: f.fn, importReader: async () => coordsReader([D2.y0], [D2.x0 + D2.dx]), store }));
  assert.equal(f.calls.get, 1);
  assert.deepEqual([t.cells, t.index[0], t.index[1]], [1, 0, 0]);
  await new Promise((r) => setTimeout(r, 0));
  assert.deepEqual([...store.m.keys()], ['native:dwd_icon_d2:etag:"v2"']);
});

test('tableFor: a kept table of the wrong size is not used', async () => {
  N.reset();
  const store = memStore();
  await store.put('native:dwd_icon_d2:etag:"v1"', { cells: 2, index: new Int32Array(10) });
  const f = coordsFetch('"v1"');
  await quiet(() => N.tableFor('dwd_icon_d2', { fetch: f.fn, importReader: async () => coordsReader(LAT, LON), store }));
  assert.equal(f.calls.get, 1);
});

test('tableFor: a failure rejects, is not kept, and the next call tries again', async () => {
  N.reset();
  const bad = coordsFetch('"v1"', { headFails: true });
  await assert.rejects(N.tableFor('dwd_icon_d2', { fetch: bad.fn, importReader: async () => coordsReader(LAT, LON) }), /HEAD 404/);
  const good = coordsFetch('"v1"');
  const t = await quiet(() => N.tableFor('dwd_icon_d2', { fetch: good.fn, importReader: async () => coordsReader(LAT, LON) }));
  assert.equal(t.cells, 2);
});

test('tableFor: coordinates without lat or lon reject', async () => {
  N.reset();
  const lib = coordsReader(LAT, LON), create = lib.OmFileReader.create;
  lib.OmFileReader.create = async (b) => { const r = await create(b); return { numberOfChildren: () => 1, getChild: async () => (await r.getChild(0)) }; };
  await assert.rejects(N.tableFor('dwd_icon_d2', { fetch: coordsFetch('"v1"').fn, importReader: async () => lib }), /no lon/);
});

test('tableFor: no answer within timeoutMs rejects instead of waiting for ever', async () => {
  N.reset();
  const hang = () => new Promise(() => {});
  await assert.rejects(N.tableFor('dwd_icon_d2', { fetch: hang, importReader: async () => coordsReader(LAT, LON), timeoutMs: 20 }), /no answer/);
});

test('tableFor: a model without a native grid rejects', async () => {
  await assert.rejects(N.tableFor('meteofrance_arome_france0025', {}), /no native grid/);
});

test('Loader._readVars: a native file comes back on the old regular grid, its size checked', async () => {
  N.reset();
  const lat = LAT, lon = LON, f = coordsFetch('"v1"');
  const field = (name, d) => ({ getName: () => name, getDimensions: () => [1, d.length], read: async () => Float32Array.from(d) });
  const lib = coordsReader(lat, lon);
  const coords = lib.OmFileReader.create;
  let cells = [21.5, 22.5];
  lib.OmFileReader.create = async (backend) => {
    if (!backend.url) return coords(backend);
    if (/HSURF\.om$/.test(backend.url)) return Object.assign(field(null, [-999, 412]), { numberOfChildren: () => 0 });
    const kids = [field('temperature_2m', cells), field('wind_u_component_10m', [1, 2])];
    return { numberOfChildren: () => kids.length, getChild: async (i) => kids[i] };
  };
  const loader = new WidgetOpenData.Loader({ model: 'dwd_icon_d2', fetchFn: f.fn, importReader: async () => lib, nativeStore: null, store: memStore() });
  const e = await quiet(() => loader._readVars({ url: 'b/dwd_icon_d2_native/2026/12/02/1200Z/2026-12-02T1500.om', validMs: 5 }, ['temperature_2m', 'wind_u_component_10m']));
  assert.deepEqual([e.ny, e.nx, e.validMs, e.data.length], [D2.ny, D2.nx, 5, 2]);
  assert.deepEqual([e.data[0][0], e.data[0][1], e.data[1][1]], [21.5, 22.5, 2]);
  assert.ok(Number.isNaN(e.data[0][5]));
  // It fits the model's grid: what the animation's fields make of it.
  assert.equal(WidgetOpenData.toModelGrid(e.data[0], e.ny, e.nx, 5, 'dwd_icon_d2').desc, D2);
  // Ground height: the sea (-999) is NaN.
  const s = await quiet(() => loader.loadSurface());
  assert.ok(Number.isNaN(s.values[0]));
  assert.equal(s.values[1], 412);
  // A file with another number of cells than the coordinates: an error.
  cells = [1, 2, 3];
  await assert.rejects(loader._readVars({ url: 'b/dwd_icon_d2_native/2026/12/02/1200Z/2026-12-02T1800.om' }, ['temperature_2m']), /3 cells, the coordinates 2/);
});

test('Loader._readVars: a file of an old folder is read as it is', async () => {
  N.reset();
  const lib = { OmDataType: { FloatArray: 20 }, OmFileReader: { create: async () => ({
    numberOfChildren: () => 1, getChild: async () => ({ getName: () => 'temperature_2m', getDimensions: () => [2, 3], read: async () => new Float32Array(6).fill(4) })
  }) } };
  const loader = new WidgetOpenData.Loader({ fetchFn: async () => assert.fail('no request'), importReader: async () => lib, nativeStore: null, store: memStore() });
  const e = await loader._readVars({ url: 'b/dwd_icon_d2/2026/11/30/1500Z/2026-11-30T1500.om' }, ['temperature_2m']);
  assert.deepEqual([e.ny, e.nx, e.data[0][5]], [2, 3, 4]);
});
